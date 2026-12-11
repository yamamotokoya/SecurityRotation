require "test_helper"

# 毎朝は「出勤を付けるだけ」(ROADMAP 2-14)の画面。基本の配置場所のチェック・印・説明と、
# ［配置から時間割まで作る］(RotationsController#daily_plan)
class DailyPlanScreensTest < ActionDispatch::IntegrationTest
  BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1".freeze

  setup { sign_in_as users(:one) }

  def base_posts!
    RotationGroup.create!(name: "正門・東口", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("12:00"), slot_duration_minutes: 60)
    @gate = Post.create!(name: "正門", rotation_type: "multi_post", rotation_group_code: "正門・東口", base_post: true)
    @east = Post.create!(name: "東口", rotation_type: "multi_post", rotation_group_code: "正門・東口", base_post: true)
  end

  def attend!(count, prefix: "出勤")
    count.times.map do |i|
      Staff.create!(name: "#{prefix}#{i}", employee_number: "#{prefix}#{i}").tap { |s| s.work_histories.create!(work_date: Date.current) }
    end
  end

  test "出勤を付けただけで、ボタン1回で配置と時間割ができ、時間割の画面へ移る" do
    base_posts!
    attend!(3)

    post daily_plan_rotation_url, params: { policy: "standard" }

    assert_redirected_to board_rotation_groups_url
    # 作れたことは時間割の画面が出ることで分かるので、一番上の「作成しました」は出さない
    assert_no_match(/時間割を作成しました/, flash[:notice].to_s)
    work_day = WorkDay.find_by!(date: Date.current)
    assert_equal [ @gate.id, @east.id ].sort, work_day.assignments.keys.map(&:to_i).sort
    assert ScheduleSlot.where(work_date: Date.current).exists?
    assert ScheduleChangeLog.where("summary LIKE ?", Funnel::SCHEDULE_CREATED_SUMMARY).exists?, "時間割を作った記録に数える"
  end

  test "上限を超えた日は、配置も時間割も作らず、配置の画面で案内を出す" do
    organizations(:one).update!(plan: "personal", trial_ends_at: 1.day.ago)
    base_posts!
    attend!(11)

    assert_no_difference -> { ScheduleSlot.where(work_date: Date.current).count } do
      post daily_plan_rotation_url
    end
    assert_redirected_to rotation_url
    assert_match "1日・1現場10人まで", flash[:alert]
    assert_equal "attendance", flash[:plan_guide]
    assert_empty WorkDay.find_by!(date: Date.current).assignments
  end

  test "配置場所か出勤者が無ければ、自動配置と同じ言葉で何が足りないかを知らせる" do
    base_posts!
    post daily_plan_rotation_url
    assert_redirected_to rotation_url
    assert_equal "本日の出勤者が選ばれていません（赤い手順）。", flash[:alert]

    follow_redirect!
    assert_select ".step.is-missing", text: /出勤者を選ぶ/
  end

  test "ほかの会社・ほかの現場の配置や時間割には触れない" do
    others = [ sites(:two), sites(:other) ].map do |site|
      Current.set(site:) do
        RotationGroup.create!(name: "よその班", rotation_type: "multi_post")
        Post.create!(name: "よその門", rotation_type: "multi_post", rotation_group_code: "よその班", base_post: true)
        Staff.create!(name: "よその人", employee_number: "Y-#{site.id}").work_histories.create!(work_date: Date.current)
        site
      end
    end
    base_posts!
    attend!(2)

    post daily_plan_rotation_url
    assert_redirected_to board_rotation_groups_url
    others.each do |site|
      assert_not WorkDay.unscoped.where(site_id: site.id, date: Date.current).where.not(assignments: {}).exists?
      assert_not PostActivation.unscoped.joins(:post).where(posts: { site_id: site.id }).exists?
    end
    assert_equal 0, ScheduleSlot.unscoped.joins(:rotation_group).where(rotation_groups: { site_id: others.map(&:id) }).count
  end

  test "配置の画面: まだ配置していない日は［配置から時間割まで作る］がオレンジ。配置だけの［自動で配置する］は無い" do
    ScheduleSlot.where(work_date: Date.current).delete_all
    base_posts!
    attend!(2)
    get rotation_url

    assert_select ".btn-primary, .btn-submit-schedule", 1
    assert_select "form[action=?] input[type=submit].btn-primary[value=?]", daily_plan_rotation_path, "配置から時間割まで作る"
    assert_select "input[type=submit][value=?][data-turbo-confirm]", "配置から時間割まで作る", 0
    assert_select "input[type=submit][value=?]", "自動で配置する", 0
    assert_select "input[type=submit][value=?]", "自動配置をやり直す", 0
    assert_select "ol.steps .step-title", text: "配置から時間割まで作る"
  end

  test "配置の画面: 作ったあとは、カードの下の［この配置で時間割を再作成する］だけがオレンジ。自動でやり直すボタンは白で畳む" do
    base_posts!
    attend!(2)
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_redirected_to board_rotation_groups_path
    get rotation_url

    assert_select ".btn-primary, .btn-submit-schedule", 1
    # すべてのカードのあと(本体の一番下)に置く
    assert_select ".rotation-main > #make-schedule:last-child form[action=?] button.btn-submit-schedule[data-turbo-confirm*=?]",
                  generate_by_code_rotation_groups_path, "時間割で変えたマスは残ります", text: "この配置で時間割を再作成する"
    # 右の欄には同じボタンを出さない(時間割へのリンクは残す)
    assert_select "form[action=?]", generate_by_code_rotation_groups_path, 1
    assert_select "#step4 form", 0
    assert_select "#step4 a[href=?]", board_rotation_groups_path
    # 自動の配置からやり直すボタンは、方針と一緒に畳み、白い枠にして、押す前に消えるものを確かめる
    assert_select "details#step3:not([open]) summary", text: /配置を自動で組み直す/
    assert_select "details#step3 select#policy_select"
    assert_select "details#step3 form[action=?] input[type=submit].btn-outline[value=?][data-turbo-confirm=?]", daily_plan_rotation_path,
                  "配置を自動で組み直す", "手動で直した配置と、時間割で変えたマスは消えて、自動の配置からやり直します。よろしいですか？"
    assert_select "input[type=submit][value=?]", "配置から時間割まで作る", 0
    assert_select ".step.is-done .step-title", text: "配置から時間割まで作る"
  end

  test "配置の画面: 配置はあるのに時間割がまだの日は、カードの下の［この配置で時間割を作る］がオレンジ" do
    base_posts!
    attend!(2)
    post daily_plan_rotation_url, params: { policy: "standard" }
    ScheduleSlot.where(work_date: Date.current).delete_all
    get rotation_url

    assert_select ".btn-primary, .btn-submit-schedule", 1
    assert_select "#make-schedule form[action=?] button.btn-submit-schedule", generate_by_code_rotation_groups_path, text: "この配置で時間割を作る"
    assert_select "#step4 form", 0
    assert_select "details#step3 input[type=submit].btn-outline[value=?][data-turbo-confirm=?]",
                  "配置を自動で組み直す", "手動で直した配置は消えて、自動の配置からやり直します。よろしいですか？"
    # 手順の3つめは、カードの下のボタンへ
    assert_select "ol.steps a.step.is-current[href='#make-schedule']"
  end

  test "配置が古い日は、上の［配置から時間割まで作る］だけがオレンジで、カードの下のボタンは白" do
    base_posts!
    attend!(2)
    post daily_plan_rotation_url, params: { policy: "standard" }
    Post.create!(name: "西口", required_count: 1, rotation_type: "single_post").post_activations.create!(active_date: Date.current)
    get rotation_url
    assert_select ".step-count", text: "作り直しが必要"

    assert_select ".btn-primary, .btn-submit-schedule", 1
    assert_select "#step3 form[action=?] input[type=submit].btn-primary[value=?]", daily_plan_rotation_path, "配置から時間割まで作る"
    assert_select "#make-schedule button.btn-outline", text: "この配置で時間割を再作成する"
  end

  test "名札をドラッグして直した配置で、［この配置で時間割を再作成する］が時間割を作り直す" do
    gate = Post.create!(name: "正門", rotation_type: "single_post", base_post: true)
    east = Post.create!(name: "東口", rotation_type: "single_post", base_post: true)
    first, second = attend!(2)
    post daily_plan_rotation_url, params: { policy: "standard" }
    on_post = ->(post) { ScheduleSlot.where(work_date: Date.current, post:).where.not(staff_id: nil).distinct.pluck(:staff_id) }
    at_gate = WorkDay.find_by!(date: Date.current).assignments[gate.id.to_s].map(&:to_i)
    assert_equal 1, at_gate.size
    gate_staff = at_gate.first
    east_staff = ([ first.id, second.id ] - [ gate_staff ]).first
    assert_equal [ gate_staff ], on_post.(gate)

    # 配置の画面で、正門の人を東口の人に重ねて入れ替える(drag_controller が送るのと同じ形)
    patch rotation_path, params: { slot_id: gate_staff, staff_id: gate_staff, target_slot_id: east_staff,
                                   from_id: gate.id.to_s, to_id: east.id.to_s }, as: :json
    assert_response :success
    assert_equal [ east_staff ], WorkDay.find_by!(date: Date.current).assignments[gate.id.to_s].map(&:to_i)
    assert_equal [ gate_staff ], on_post.(gate), "押すまでは前の時間割のまま"

    post generate_by_code_rotation_groups_url
    assert_redirected_to board_rotation_groups_path
    assert_equal [ east_staff ], on_post.(gate), "直したあとの配置で作り直される"
    assert_equal [ gate_staff ], on_post.(east)
    assert_equal [ east_staff ], WorkDay.find_by!(date: Date.current).assignments[gate.id.to_s].map(&:to_i), "配置は直したまま"
  end

  test "出勤登録の画面に［配置から時間割まで作る］を出す(毎朝の仕上げなので、この画面のオレンジはこれだけ)" do
    base_posts!
    attend!(2)
    get staffs_url

    assert_select ".daily-plan-card", text: /出勤 2人 ／ 必要な配置場所 2カ所/
    assert_select ".daily-plan-card form[action=?] button.btn-primary", daily_plan_rotation_path, text: "配置から時間割まで作る"
    assert_select ".btn-primary", 1
    assert_select "#bulk-attend-form button.btn-outline", text: /チェックをつけた人を出勤にする/
  end

  test "出勤登録の画面: 出勤者が足りない日は、押す前の確認に足りない人数を出す" do
    base_posts!
    attend!(1)
    get staffs_url

    form = css_select(".daily-plan-card form").first
    assert_match(/\A出勤者が1人足りません（必要 2人 ／ 出勤 1人）。人が入らない配置場所があります。.*か？\z/, form["data-turbo-confirm"])
  end

  # 2026-12-11 新しい配置場所は、チェックを入れた状態で始める(PostsController#new)
  test "配置場所の登録で「基本の配置場所に設定する」は最初から付いていて、保存され、一覧には「基本」の印を出さない" do
    get new_post_url
    assert_select "input[type=checkbox][name=?][checked]", "post[base_post]"
    assert_select "a[href=?]", help_path(anchor: "help-base-posts"), text: "くわしい説明"

    post posts_url, params: { post: { name: "北門", required_count: 1, min_a_count: 0, rotation_type: "single_post", base_post: "1" } }
    created = Post.find_by!(name: "北門")
    assert created.base_post?

    # 印は全部の行に付いて見分けにならないので出さない(2026-12-04 本番の画面の見直し 16)。必要になる動きはそのまま
    get posts_url
    assert_select ".badge-base", 0
    get edit_post_url(created)
    assert_select "input[type=checkbox][name=?][checked]", "post[base_post]"
    assert_select "#post-base-help", text: /基本にすると、毎日自動で「必要」になります/

    patch post_url(created), params: { post: { base_post: "0" } }
    assert_not created.reload.base_post?
    get edit_post_url(created)
    assert_select "input[type=checkbox][name=?]:not([checked])", "post[base_post]"
  end

  test "使い方のページに「基本の配置場所」の節がある" do
    get help_url
    assert_select "#help-base-posts", text: "基本の配置場所"
    assert_select "section[aria-labelledby=help-base-posts]", text: /全部外した日も同じです/
  end

  test "見本でも使え、初めて時間割を作ったら見本の数に1人足す" do
    cookies.delete("session_id")
    VisitorMemory.reset!
    post demo_url, headers: { "User-Agent" => BROWSER }
    assert_difference -> { DailyPageVisit.where(page: "demo_schedule").sum(:visitors) } => 1 do
      post daily_plan_rotation_url
    end
    assert_redirected_to board_rotation_groups_url
  ensure
    VisitorMemory.reset!
  end
end
