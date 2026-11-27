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
    assert_match "「標準（条件を守る）」の方針で自動配置し、ローテーションごとに1件の時間割を作成しました。", flash[:notice]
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

  test "配置の画面: 作ったあとは確かめて直す画面。オレンジは無く、直した配置で作り直すボタンと時間割へのリンクを出す" do
    base_posts!
    attend!(2)
    post daily_plan_rotation_url, params: { policy: "standard" }
    assert_redirected_to board_rotation_groups_path
    get rotation_url

    assert_select ".btn-primary, .btn-submit-schedule", 0
    assert_select "form[action=?] .btn-outline[data-turbo-confirm*=?]", generate_by_code_rotation_groups_path, "時間割の画面で手動で変えた分は元に戻ります"
    assert_select "form[action=?] button, form[action=?] input[type=submit]", generate_by_code_rotation_groups_path, generate_by_code_rotation_groups_path,
                  text: "この配置で時間割を作り直す"
    assert_select "input[type=submit].btn-outline[value=?][data-turbo-confirm*=?]", "配置から時間割まで作る", "作り直します"
    assert_select "#step4 a[href=?]", board_rotation_groups_path
    assert_select ".step.is-done .step-title", text: "配置から時間割まで作る"
  end

  test "配置の画面: 配置はあるのに時間割がまだの日は［この配置で時間割を作る］がオレンジ(手動で動かした配置を作り直さない)" do
    base_posts!
    attend!(2)
    post daily_plan_rotation_url, params: { policy: "standard" }
    ScheduleSlot.where(work_date: Date.current).delete_all
    get rotation_url

    assert_select ".btn-primary, .btn-submit-schedule", 1
    assert_select "form[action=?] .btn-submit-schedule", generate_by_code_rotation_groups_path
    assert_select "input[type=submit].btn-outline[value=?][data-turbo-confirm*=?]", "配置から時間割まで作る", "作り直します"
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

  test "配置場所の登録で「基本の配置場所に設定する」は最初は外れていて、付けると保存され、一覧と詳細に印が出る" do
    get new_post_url
    assert_select "input[type=checkbox][name=?]:not([checked])", "post[base_post]"
    assert_select "a[href=?]", help_path(anchor: "help-base-posts"), text: "くわしい説明"

    post posts_url, params: { post: { name: "北門", required_count: 1, min_a_count: 0, rotation_type: "single_post", base_post: "1" } }
    created = Post.find_by!(name: "北門")
    assert created.base_post?

    get posts_url
    assert_select "##{ActionView::RecordIdentifier.dom_id(created)} .badge-base", text: "基本"
    get post_url(created)
    assert_select ".page-title .badge-base", text: "基本"

    patch post_url(created), params: { post: { base_post: "0" } }
    assert_not created.reload.base_post?
    get posts_url
    assert_select "##{ActionView::RecordIdentifier.dom_id(created)} .badge-base", 0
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
