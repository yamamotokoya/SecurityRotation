require "test_helper"

# 個人プランで上限に当たったときの案内(PlanGuide・shared/_plan_guide)。
# プランごとの出し分け・フラッシュでのリンクの組み立て・数え方
class PlanGuidesTest < ActionDispatch::IntegrationTest
  BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
  STATES = {
    "試用中" => { plan: "personal", trial_ends_at: 10.days.from_now, subscription_status: nil },
    "無料" => { plan: "personal", trial_ends_at: 1.day.ago, subscription_status: nil },
    "支払い中" => { plan: "personal", trial_ends_at: 1.day.ago, subscription_status: "active" },
    "法人" => { plan: "corporate" },
    "complimentary" => { plan: "complimentary" }
  }.freeze

  setup do
    @organization = organizations(:one)
  end

  def as(state)
    @organization.update!(**STATES.fetch(state))
    @organization
  end

  test "出すのは個人プラン(試用中・無料・支払い中)だけ。法人・complimentary・知らない場面には出さない" do
    STATES.each_key do |state|
      organization = as(state)
      PlanGuide::KINDS.each do |kind|
        guide = PlanGuide.for(kind, organization)
        if organization.personal?
          assert guide, "#{state} #{kind}"
          assert guide.corporate_text.start_with?("法人プラン"), kind
        else
          assert_nil guide, "#{state} #{kind}"
        end
      end
    end
    assert_nil PlanGuide.for("<script>", as("無料"))
    assert_nil PlanGuide.for(nil, as("無料"))
  end

  test "個人プランで支払えばできることは、無料プランの人数と記録の期間だけ。金額・人数は定数から" do
    free = as("無料")
    assert_equal "月#{Organization::MONTHLY_PRICE_YEN}円の個人プランなら、1日#{Organization::PERSONAL_ATTENDANCE_LIMIT}人まで出勤にできます。",
                 PlanGuide.for("attendance", free).personal_text
    assert_includes PlanGuide.for("records", free).personal_text, "直近#{Organization::RECORD_VIEW_DAYS_PERSONAL}日"
    %w[site user csv trouble].each { |kind| assert_nil PlanGuide.for(kind, free).personal_text, kind }
    %w[試用中 支払い中].each do |state|
      organization = as(state)
      PlanGuide::KINDS.each { |kind| assert_nil PlanGuide.for(kind, organization).personal_text, "#{state} #{kind}" }
    end
  end

  test "言い切りの言葉と古い呼び方を使わない" do
    texts = STATES.keys.first(3).flat_map do |state|
      organization = as(state)
      PlanGuide::KINDS.flat_map { |kind| PlanGuide.for(kind, organization).then { |guide| [ guide.personal_text, guide.corporate_text ] } }
    end.compact.join
    %w[最適 必ず 公平 隊員 ポスト 循環グループ 巡回順].each { |word| assert_not_includes texts, word, word }
  end

  test "出勤の上限: フラッシュの下に、案内・お支払い・法人の申し込み・資料のリンクを出す(オレンジは増やさない)" do
    as("無料")
    sign_in_as users(:one)
    Organization::FREE_ATTENDANCE_LIMIT.times { |i| Staff.create!(name: "出勤#{i}", employee_number: "G#{i}").work_histories.create!(work_date: Date.current) }
    post toggle_attendance_staff_url(staffs(:two))
    follow_redirect!
    assert_select ".flash-alert", text: /無料プランで出勤にできるのは、1日・1現場#{Organization::FREE_ATTENDANCE_LIMIT}人までです。/
    assert_select ".plan-guide-flash[data-plan-guide=attendance]" do
      assert_select "a[href=?]", billing_path, text: "お支払いの画面へ"
      assert_select "a[href=?]", apply_path(type: "corporate"), text: "法人プランを申し込む"
      assert_select "a[href=?]", for_company_path, text: "会社に相談するときの資料（そのまま渡せます）"
      assert_select ".btn-primary", count: 0
    end

    # 案内は次の画面には残らない
    get staffs_path
    assert_select ".plan-guide-flash", count: 0
  end

  def fill_attendance!(count = Organization::FREE_ATTENDANCE_LIMIT)
    count.times { |i| Staff.create!(name: "出勤#{i}", employee_number: "H#{i}").work_histories.create!(work_date: Date.current) }
  end

  test "スタッフの名前がフラッシュに入る道(貼り付けで登録できなかった人)でも、名前の HTML は文字のまま出す" do
    as("無料")
    sign_in_as users(:one)
    fill_attendance!
    rows = {
      "0" => { include: "1", employee_number: "", name: "<b>太字</b>", name_kana: "abc" }, # フリガナが不正で登録できない
      "1" => { include: "1", employee_number: "", name: "出勤にしない人" } # 上限で名簿にだけ入る
    }
    post paste_save_staffs_url, params: { attend: "1", rows: }
    assert_equal "attendance", flash[:plan_guide]
    assert_match "<b>太字</b>", flash[:alert]
    follow_redirect!
    assert_select ".flash-alert b", count: 0
    assert_includes css_select(".flash-alert").text, "<b>太字</b>"
    assert_select ".plan-guide-flash[data-plan-guide=attendance]", count: 1
    assert_not_includes response.body, "<b>太字</b>"
  end

  test "写真の取り込み(photo_save)・班ごとの時間割の作成(generate_schedule)でも、上限の案内を付ける" do
    as("無料")
    sign_in_as users(:one)
    fill_attendance!
    ENV["STAFF_PHOTO_IMPORT_ENABLED"] = "1"
    post photo_save_staffs_url, params: { rows: { "0" => { include: "1", employee_number: "P1", name: "写真の人" } } }
    assert_equal "attendance", flash[:plan_guide]
    assert_match "名簿にだけ入れ", flash[:alert]

    Staff.create!(name: "11人目", employee_number: "H99").work_histories.create!(work_date: Date.current)
    post generate_schedule_rotation_group_url(rotation_groups(:one))
    assert_equal "attendance", flash[:plan_guide]
  ensure
    ENV.delete("STAFF_PHOTO_IMPORT_ENABLED")
  end

  test "管理者でない人には、お支払いのボタンを出さず、管理者が登録できると出す" do
    # 個人プランの現場の責任者は、試用中にだけいる(試用のあとはログインできない)。部品だけで確かめる
    guide = PlanGuide.for("records", as("無料"))
    Current.set(session: users(:two).sessions.create!) do
      html = ApplicationController.render(partial: "shared/plan_guide", locals: { guide:, in_flash: false, actions: true })
      assert_not_includes html, billing_path
      assert_includes html, "お支払いは会社の管理者が登録できます。"
    end
  end

  test "ボタンの組は1画面に1つ: 記録の画面で期間の外と CSV が重なっても、ボタンは1組" do
    as("無料")
    sign_in_as users(:one)
    get records_path(date: (Date.current - 30).iso8601)
    assert_select ".plan-guide", count: 2
    assert_select ".plan-guide-actions", count: 1
    assert_select ".notice-card .plan-guide-actions"
    assert_select "a[href=?]", for_company_path, count: 1
  end

  test "フラッシュの案内があるときは、同じ場面の画面の中の案内を出さず、ほかの場面は文だけ" do
    as("支払い中")
    sign_in_as users(:one)
    post organization_sites_url, params: { site: { name: "2つ目" } }
    follow_redirect!
    assert_select ".plan-guide-flash[data-plan-guide=site]", count: 1
    assert_select ".plan-guide[data-plan-guide=site]", count: 1 # フラッシュの分だけ
    assert_select ".plan-guide[data-plan-guide=user]", count: 1
    assert_select ".plan-guide-actions", count: 1
    assert_select ".plan-guide-flash .plan-guide-actions", count: 1

    get record_export_path(kind: "schedule")
    follow_redirect!
    assert_select ".plan-guide[data-plan-guide=csv]", count: 1
    assert_select ".plan-guide-actions", count: 1
  end

  test "支払い中の出勤人数の案内には、法人プランの金額を出す" do
    assert_equal "法人プラン（1事業所ごとに月#{Organization::CORPORATE_MONTHLY_PRICE_YEN.to_fs(:delimited)}円）なら、出勤の人数に上限はありません。",
                 PlanGuide.for("attendance", as("支払い中")).corporate_text
    assert_equal "法人プランなら、出勤の人数に上限はありません。", PlanGuide.for("attendance", as("無料")).corporate_text
  end

  test "2つ目の現場・ログインできる人: 会社の設定の画面に、お試しのあとの個人プランで案内を出す。試用中・法人・complimentary には出さない" do
    sign_in_as users(:one)
    as("支払い中")
    get organization_path
    assert_select ".plan-guide[data-plan-guide=site]", text: /会社の名簿1つで複数の現場/
    assert_select ".plan-guide[data-plan-guide=user]", text: /事務所の人や現場の責任者/
    assert_select ".plan-guide a[href=?]", billing_path, count: 0 # 支払っても変わらないので、お支払いへは出さない

    %w[試用中 法人 complimentary].each do |state|
      as(state)
      get organization_path
      assert_select ".plan-guide", count: 0, message: state
    end
  end

  test "2つ目の現場・ログインできる人をサーバーで止めたときも、フラッシュの下に案内を出す" do
    as("支払い中")
    sign_in_as users(:one)
    post organization_sites_url, params: { site: { name: "3つ目" } }
    assert_equal "site", flash[:plan_guide]
    follow_redirect!
    assert_select ".plan-guide-flash[data-plan-guide=site]"
  end

  test "CSV・トラブル報告: お試しのあとの個人プラン(支払い中・無料)では、法人の案内と資料のリンクを出す。試用中は使える" do
    sign_in_as users(:one)
    as("試用中")
    get records_path
    assert_select "#csv-export .plan-guide", count: 0
    assert_select "#csv-export form"
    get trouble_reports_path
    assert_select ".trouble-plan-guide", count: 0
    %w[無料 支払い中].each do |state|
      as(state)
      get records_path
      assert_select "#csv-export .plan-guide[data-plan-guide=csv] a[href=?]", for_company_path, { count: 1 }, state
      get trouble_reports_path
      assert_select ".trouble-plan-guide .plan-guide[data-plan-guide=trouble] a[href=?]", for_company_path, { count: 1 }, state
    end
  end

  test "止められたとき(limit/)と画面を開いただけ(limit_view/)を分けて数え、数字の画面に出す(先読み・ロボットは数えない)" do
    as("支払い中")
    sign_in_as users(:one)
    get organization_path, headers: { "User-Agent" => BROWSER }
    get organization_path, headers: { "User-Agent" => BROWSER }
    get organization_path, headers: { "User-Agent" => BROWSER, "Sec-Purpose" => "prefetch" }
    get organization_path, headers: { "User-Agent" => "Googlebot/2.1" }
    assert_equal 2, DailyPageVisit.where(page: "limit_view/site").sum(:views)
    assert_equal 2, DailyPageVisit.where(page: "limit_view/user").sum(:views)
    assert_equal 0, DailyPageVisit.where(page: "limit/site").sum(:views)

    post organization_sites_url, params: { site: { name: "2つ目" } }, headers: { "User-Agent" => BROWSER }
    follow_redirect!(headers: { "User-Agent" => BROWSER })
    assert_equal 1, DailyPageVisit.where(page: "limit/site").sum(:views)
    assert_equal 2, DailyPageVisit.where(page: "limit_view/site").sum(:views), "フラッシュのある画面では、同じ場面の画面の中の案内は出さず数えない"
    assert_equal 0, DailyPageVisit.where(page: PlanGuide.visit_pages).sum(:visitors)

    users(:one).update!(operator: true)
    as("complimentary")
    get funnel_path
    assert_select "section[aria-labelledby=funnel-limit] tr", text: /2つ目の現場\s*1回\s*2回/
  end

  test "出勤が上限を超えた日は、時間割の無い班へのドラッグ(add_staff)で時間割を一から作らない。時間割のある班は今まで通り" do
    as("無料")
    sign_in_as users(:one)
    fill_attendance!(Organization::FREE_ATTENDANCE_LIMIT + 1)
    group = rotation_groups(:one)
    group.slots_on(Date.current).delete_all
    staff = Staff.attending_on(Date.current).first

    assert_no_difference -> { ScheduleSlot.count } do
      post add_staff_rotation_group_url(group), params: { staff_id: staff.id }, as: :json
    end
    assert_response :unprocessable_entity
    assert_match "出勤を#{Organization::FREE_ATTENDANCE_LIMIT}人までにしてから作成してください", response.parsed_body["message"]
    assert_equal "attendance", flash[:plan_guide]
    assert_not RotationGroupStaff.exists?(rotation_group: group, staff:, work_date: Date.current)

    as("法人")
    post add_staff_rotation_group_url(group), params: { staff_id: staff.id }, as: :json
    assert_response :success
  end

  test "出勤が上限を超えた日は、配置場所を消したときも時間割の無い班を一から作らず、案内を出す" do
    as("無料")
    sign_in_as users(:one)
    fill_attendance!(Organization::FREE_ATTENDANCE_LIMIT + 1)
    group = rotation_groups(:one)
    extra = Current.set(site: sites(:one)) { Post.create!(name: "東門", rotation_type: "multi_post", required_count: 1) }
    RotationGroupPost.create!(rotation_group: group, post: extra)
    group.slots_on(Date.current).delete_all
    post = extra

    assert_no_difference -> { group.slots_on(Date.current).count } do
      delete post_url(post)
    end
    assert_equal "attendance", flash[:plan_guide]
    assert_match "の時間割は作っていません", flash[:alert]
  end

  test "配置場所を消したとき: メンバーのいない班は、上限を超えた日でも案内を出さない" do
    as("無料")
    sign_in_as users(:one)
    fill_attendance!(Organization::FREE_ATTENDANCE_LIMIT + 1)
    group = rotation_groups(:one)
    RotationGroupStaff.where(rotation_group: group).delete_all
    extra = Current.set(site: sites(:one)) { Post.create!(name: "東門", rotation_type: "multi_post", required_count: 1) }
    RotationGroupPost.create!(rotation_group: group, post: extra)
    group.slots_on(Date.current).delete_all

    delete post_url(extra)
    assert_nil flash[:plan_guide]
    assert_nil flash[:alert]
  end

  test "配置場所を消したとき: 消した配置場所のコマだけだった班も、時間割の有る班として作り直す" do
    as("無料")
    sign_in_as users(:one)
    fill_attendance!(Organization::FREE_ATTENDANCE_LIMIT + 1)
    group = rotation_groups(:one)
    extra = Current.set(site: sites(:one)) { Post.create!(name: "東門", rotation_type: "multi_post", required_count: 1) }
    RotationGroupPost.create!(rotation_group: group, post: extra)
    group.slots_on(Date.current).delete_all
    ScheduleSlot.create!(rotation_group: group, post: extra, staff: staffs(:one), work_date: Date.current,
                         start_time: "08:00", end_time: "08:30", slot_type: :duty)

    generated = []
    RotationScheduleGenerator.stub(:new, ->(g, **) { generated << g.id; Struct.new(:call).new(true) }) do
      delete post_url(extra)
    end
    assert_equal [ group.id ], generated
    assert_nil flash[:plan_guide]
  end

  test "配置場所の作成・変更(PostGroupMembership.sync!): 上限を超えた日は、時間割の有る班だけ作り直し、無い班は案内を出す" do
    as("無料")
    sign_in_as users(:one)
    fill_attendance!(Organization::FREE_ATTENDANCE_LIMIT + 1)
    post = posts(:one)
    group = Current.set(site: sites(:one)) { RotationGroup.for_post!(post) }
    RotationGroupStaff.find_or_create_by!(rotation_group: group, staff: staffs(:one), work_date: Date.current)
    ScheduleSlot.where(work_date: Date.current).delete_all

    generated = []
    RotationScheduleGenerator.stub(:new, ->(g, **) { generated << g.id; Struct.new(:call).new(true) }) do
      patch post_url(post), params: { post: { notes: "メモ1" } }
    end
    assert_empty generated
    assert_equal "attendance", flash[:plan_guide]
    assert_match "の時間割は作っていません", flash[:alert]
    follow_redirect!

    ScheduleSlot.create!(rotation_group: group, post:, staff: staffs(:one), work_date: Date.current,
                         start_time: "08:00", end_time: "08:30", slot_type: :duty)
    RotationScheduleGenerator.stub(:new, ->(g, **) { generated << g.id; Struct.new(:call).new(true) }) do
      patch post_url(post), params: { post: { notes: "メモ2" } }
    end
    assert_includes generated, group.id
    assert_nil flash[:plan_guide]
  end

  test "PostGroupMembership.sync! は、上限を超えていない日は今まで通り作り、作らなかった班は無い" do
    as("無料")
    Current.set(site: sites(:one), work_date: Date.current) do
      assert_equal [], PostGroupMembership.sync!(posts(:one))
    end
  end

  test "写真の取り込みで保存に失敗したときは、上限の案内を付けない" do
    as("無料")
    sign_in_as users(:one)
    fill_attendance!
    ENV["STAFF_PHOTO_IMPORT_ENABLED"] = "1"
    Staff.stub(:upsert_from_roster_row!, ->(**) { raise "読み取りの失敗" }) do
      post photo_save_staffs_url, params: { rows: { "0" => { include: "1", employee_number: "P1", name: "写真の人" } } }
    end
    assert_match "保存できませんでした", flash[:alert]
    assert_nil flash[:plan_guide]
  ensure
    ENV.delete("STAFF_PHOTO_IMPORT_ENABLED")
  end

  test "出勤の上限の案内が出ているときは、上の帯のお支払いへのリンクを出さない(ボタンを2つ並べない)" do
    as("無料")
    sign_in_as users(:one)
    get staffs_path
    assert_select ".account-notice a[href=?]", billing_path, count: 1

    fill_attendance!
    post toggle_attendance_staff_url(staffs(:two))
    follow_redirect!
    assert_select ".account-notice a[href=?]", billing_path, count: 0
    assert_select ".plan-guide-flash a[href=?]", billing_path, count: 1
  end

  test "add_staff で止めたときは、画面側が alert を出さないよう plan_guide を返す" do
    as("無料")
    sign_in_as users(:one)
    fill_attendance!(Organization::FREE_ATTENDANCE_LIMIT + 1)
    group = rotation_groups(:one)
    group.slots_on(Date.current).delete_all
    post add_staff_rotation_group_url(group), params: { staff_id: Staff.attending_on(Date.current).first.id }, as: :json
    assert_equal "attendance", response.parsed_body["plan_guide"]
  end
end
