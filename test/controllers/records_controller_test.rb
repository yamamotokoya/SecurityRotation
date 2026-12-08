require "test_helper"

class RecordsControllerTest < ActionDispatch::IntegrationTest
  include RecordTestHelper

  setup do
    @date = Date.current - 2
    @group = record_group("記録の班")
    @gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post")
    @east = Post.create!(name: "東門", required_count: 1, rotation_type: "single_post")
    @suzuki = Staff.create!(name: "鈴木", employee_number: "R001")
    @tanaka = Staff.create!(name: "田中", employee_number: "R002")
    @yamada = Staff.create!(name: "山田", employee_number: "R003")
    record_slot(@group, @yamada, "09:00", "10:00", date: @date, post: @gate)
    record_slot(@group, @suzuki, "09:00", "10:00", date: @date, post: @east)
    record_slot(@group, @suzuki, "10:00", "11:00", date: @date, post: @gate)
    record_slot(@group, @yamada, "10:00", "11:00", date: @date, type: :rest)
    record_slot(@group, @tanaka, "11:00", "12:00", date: @date, post: @gate)
    record_slot(@group, @suzuki, "11:00", "12:00", date: @date, type: :rest)
    ScheduleRecorder.new(sites(:one)).record!(@date)
    @organization = organizations(:one)
  end

  test "日付だけ選ぶと、配置場所ごとの一覧・変更の記録・メモが出る" do
    ScheduleChangeLog.create!(work_date: @date, summary: "名札の入れ替え", user_email: "one@example.com",
                              details: [ "10:00〜11:00 正面ゲート: 田中 → 鈴木" ])
    DayNote.create!(work_date: @date, body: "13時に正面ゲートで来場者とトラブル、鈴木さん対応", user_email: "one@example.com")
    sign_in_as users(:one)

    get records_path(date: @date)
    assert_response :success
    assert_match "記録済み", response.body
    assert_match "配置場所ごとの一覧", response.body
    assert_select ".record-post .card-title", text: "正面ゲート"
    assert_select ".record-post .card-title", text: "東門"
    assert_match "休憩・待機（記録の班）", response.body
    assert_match "10:00〜11:00 正面ゲート: 田中 → 鈴木", response.body
    assert_match "13時に正面ゲートで来場者とトラブル", response.body
  end

  test "配置場所と時間で絞り込むと、その時間にいた人と前後の交代・休憩が出る" do
    sign_in_as users(:one)

    get records_path(date: @date, post: "正面ゲート", time: "10:15")
    assert_response :success
    assert_select ".record-focus .card-title", text: "10:15に「正面ゲート」にいた人"
    assert_select ".record-focus-name", text: /鈴木（R001）/
    assert_select ".record-focus-name", count: 1
    # 鈴木の前後: 東門 → (正面ゲート) → 休憩
    assert_match "その前: 09:00〜10:00 東門", response.body
    assert_match "そのあと: 11:00〜12:00 休憩（記録の班）", response.body
    # 正面ゲートの前後の交代: 山田 → 鈴木 → 田中
    assert_select ".record-focus table tr", text: /09:00〜10:00\s*山田/
    assert_select ".record-focus table tr", text: /11:00〜12:00\s*田中/
  end

  test "その時間その場所に誰もいなければ、そう伝える" do
    sign_in_as users(:one)
    get records_path(date: @date, post: "東門", time: "11:30")
    assert_match "には誰も入っていませんでした", response.body
  end

  test "書き写したあとで時間割を作り直しても、記録の画面は書き写したときのまま" do
    @group.slots_on(@date).delete_all
    record_slot(@group, @tanaka, "10:00", "11:00", date: @date, post: @gate)
    sign_in_as users(:one)

    get records_path(date: @date, post: "正面ゲート", time: "10:15")
    assert_select ".record-focus-name", text: /鈴木/
  end

  test "まだ書き写していない今日の分は、記録になる予定の時刻を出し、今の時間割を参考に見せる" do
    record_slot(@group, @tanaka, "13:00", "14:00", date: Date.current, post: @gate)
    sign_in_as users(:one)

    travel_to(at_time(Date.current, "12:00")) { get records_path(date: Date.current) }
    assert_match "まだ記録になっていません", response.body
    # 記録の班(17:00)とフィクスチャの班(日付をまたぐ)のうち、一番遅い終わりを出す
    assert_match(/今日の分は、勤務が終わってから記録になります（(翌日 )?\d{1,2}:\d{2}ごろ）。それまでは今の時間割を出しています/, response.body)
    assert_match "田中（R002）", response.body
  end

  test "その日の終業が今日のうちなら、その時刻を案内する" do
    Current.set(site: sites(:two)) do
      group = record_group("今日の班", start_at: "08:00", end_at: "18:00")
      record_slot(group, Staff.create!(name: "今日の人"), "09:00", "10:00", date: Date.current, type: :rest)
    end
    sign_in_as users(:one), site: sites(:two)

    travel_to(at_time(Date.current, "12:00")) { get records_path(date: Date.current) }
    assert_match "今日の分は、勤務が終わってから記録になります（18:30ごろ）", response.body
  end

  test "メモは記録の画面から書き足せ、書いた人のメールアドレスが残る(書き写しのあとでも)" do
    sign_in_as users(:two)
    post day_notes_path, params: { day_note: { work_date: @date, body: "正面ゲートで落とし物" }, return_to: records_path(date: @date) }
    assert_redirected_to records_path(date: @date)

    note = DayNote.sole
    assert_equal [ @date, "two@example.com", sites(:one) ], [ note.work_date, note.user_email, note.site ]
    follow_redirect!
    assert_match "正面ゲートで落とし物", response.body
  end

  test "時間割の画面には、その日のメモの件数と「記録」の「その日のメモ」へのリンクだけを出す(書く欄は記録にまとめた)" do
    DayNote.create!(work_date: Date.current, body: "朝の搬入が遅れた", user_email: "one@example.com")
    sign_in_as users(:one)
    get board_rotation_groups_path
    assert_select ".board-notes-card", text: /本日のメモ\s*1件/
    assert_select ".board-notes a[href=?]", records_path(tab: "notes", date: Date.current), text: "メモを見る・書く"
    assert_select "form[action=?]", day_notes_path, 0
    assert_no_match "朝の搬入が遅れた", response.body
  end

  test "空のメモは残さない" do
    sign_in_as users(:one)
    post day_notes_path, params: { day_note: { work_date: @date, body: " " } }
    assert_not DayNote.exists?
    assert_match "メモを入れてください", flash[:alert]
  end

  test "外のサイトへは戻らない" do
    sign_in_as users(:one)
    post day_notes_path, params: { day_note: { work_date: @date, body: "メモ" }, return_to: "https://evil.example.com/" }
    assert_redirected_to records_path(date: @date)
  end

  # ---- 見られる期間 ----

  def free_tier! = @organization.update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: nil)

  def record_on(date)
    record_slot(@group, @tanaka, "10:00", "11:00", date:, post: @gate)
    ScheduleRecorder.new(sites(:one)).record!(date)
  end

  test "無料プランは今日を含めて直近7日まで見られ、その前は法人プランの案内と申し込みへのリンクを出す(個人プランへは誘わない)" do
    free_tier!
    record_on(Date.current - 6)
    record_on(Date.current - 7)
    sign_in_as users(:one)

    get records_path(date: Date.current - 6)
    assert_match "記録済み", response.body

    get records_path(date: Date.current - 7)
    assert_match "今のプランでは見られません", response.body
    assert_select ".notice-card .plan-guide", text: /個人プラン/, count: 0
    assert_select ".notice-card .plan-guide", text: /法人プランなら、期間の制限なく見られます。/
    assert_select ".notice-card a[href=?]", billing_path, count: 0
    assert_select ".notice-card a[href=?]", apply_path(type: "corporate")
    assert_no_match "田中（R002）", response.body
    assert ScheduleRecordDay.exists?(work_date: Date.current - 7), "期間の外の記録も消さない"
  end

  test "個人プラン(支払い中)は1年まで見られ、その前は法人の申し込みへのリンクを出す" do
    @organization.update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: "active")
    record_on(Date.current - 364)
    record_on(Date.current - 365)
    sign_in_as users(:one)

    get records_path(date: Date.current - 364)
    assert_match "記録済み", response.body

    get records_path(date: Date.current - 365)
    assert_match "今のプランでは見られません", response.body
    assert_select ".notice-card a[href=?]", apply_path(type: "corporate")
    assert_select ".notice-card a[href=?]", billing_path, count: 0
  end

  test "お試し中は1年まで見られる" do
    @organization.update!(plan: "personal", trial_ends_at: 10.days.from_now, subscription_status: nil)
    record_on(Date.current - 300)
    sign_in_as users(:one)

    get records_path(date: Date.current - 300)
    assert_match "記録済み", response.body
  end

  test "法人プランは期間の制限なく見られる" do
    @organization.update!(plan: "corporate")
    record_on(Date.current - 1000)
    sign_in_as users(:one)

    get records_path(date: Date.current - 1000)
    assert_match "記録済み", response.body
  end

  test "見られる期間の外の日には、メモを書けない" do
    free_tier!
    sign_in_as users(:one)
    post day_notes_path, params: { day_note: { work_date: Date.current - 30, body: "古いメモ" } }
    assert_not DayNote.exists?
  end

  # ---- ほかの現場・ほかの会社 ----

  test "ほかの現場の記録・メモ・変更の記録は見えない" do
    Current.set(site: sites(:two)) do
      group = record_group("別現場の班")
      record_slot(group, Staff.create!(name: "別現場の隊員"), "10:00", "11:00", date: @date, type: :rest)
      ScheduleRecorder.new(sites(:two)).record!(@date)
      DayNote.create!(work_date: @date, body: "別現場のメモ")
      ScheduleChangeLog.create!(work_date: @date, summary: "別現場の変更")
    end

    # 現場1だけの責任者が、現場2に切り替えようとしても見えない
    sign_in_as users(:two), site: sites(:two)
    get records_path(date: @date)
    assert_response :success
    assert_match "鈴木（R001）", response.body
    assert_no_match "別現場の隊員", response.body
    assert_no_match "別現場のメモ", response.body
    assert_no_match "別現場の変更", response.body
  end

  test "ほかの会社の記録は見えず、ほかの会社の現場にメモも書けない" do
    other_user = User.create!(email_address: "other@example.com", password: "password", organization: organizations(:other), role: "admin")
    Current.set(site: sites(:other)) do
      group = record_group("他社の班")
      record_slot(group, Staff.create!(name: "他社の隊員"), "10:00", "11:00", date: @date, type: :rest)
      ScheduleRecorder.new(sites(:other)).record!(@date)
    end

    sign_in_as users(:one), site: sites(:other)
    get records_path(date: @date)
    assert_no_match "他社の隊員", response.body

    post day_notes_path, params: { day_note: { work_date: @date, body: "他社に書くメモ" } }
    assert_equal organizations(:one), DayNote.unscoped.sole.site.organization

    sign_out
    sign_in_as other_user, site: sites(:other)
    get records_path(date: @date)
    assert_match "他社の隊員", response.body
    assert_no_match "鈴木（R001）", response.body
  end

  test "ログインしていなければ見られない" do
    get records_path(date: @date)
    assert_redirected_to new_session_path
  end

  test "スタッフ向けの共有ページには、メモも変更の記録も出さない" do
    DayNote.create!(work_date: Date.current, body: "共有に出してはいけないメモ")
    ScheduleChangeLog.create!(work_date: Date.current, summary: "共有に出してはいけない変更")
    sign_in_as users(:one)
    post share_link_path
    token = WorkDay.find_by!(date: Date.current).share_token
    sign_out

    get shared_schedule_path(token)
    assert_response :success
    assert_no_match "共有に出してはいけないメモ", response.body
    assert_no_match "共有に出してはいけない変更", response.body
    assert_no_match "記録", response.body
  end

  test "上の帯に「記録」のメニューが出る" do
    sign_in_as users(:two)
    get records_path
    assert_select ".navbar a.nav-link-active", text: "記録"
    # 上の帯は「配置」(2026-11-26 に「自動配置」から変えた)。スマホでも「その他」で畳まず、横にスクロールする
    assert_select ".navbar a.nav-link", text: "配置"
    assert_select ".navbar a.nav-link", text: "自動配置", count: 0
    assert_select ".nav-more-toggle", count: 0
    assert_select ".navbar-links[data-controller=?]", "nav-scroll"
  end

  test "まだ記録になっていない今日の分は、消した配置場所にいた人も参考に出す" do
    record_slot(@group, @tanaka, "10:00", "11:00", date: Date.current, post: @east)
    travel_to(at_time(Date.current, "15:00")) { @east.destroy! }
    sign_in_as users(:one)

    get records_path(date: Date.current, post: "東門", time: "10:30")
    assert_select ".record-focus-name", text: /田中（R002）.*時間割から削除/
  end

  test "現場の責任者は、セッションに担当外の現場が残っていても、その現場の記録を見られない" do
    Current.set(site: sites(:two)) do
      group = record_group("担当外の班")
      record_slot(group, Staff.create!(name: "担当外の隊員"), "10:00", "11:00", date: @date, type: :rest)
      ScheduleRecorder.new(sites(:two)).record!(@date)
    end
    membership = SiteMembership.create!(user: users(:two), site: sites(:two))
    sign_in_as users(:two), site: sites(:two) # セッションに現場2が入る
    membership.destroy! # そのあと担当から外れた

    get records_path(date: @date)
    assert_response :success
    assert_no_match "担当外の隊員", response.body
    assert_match "鈴木（R001）", response.body
  end

  test "メモに書いたタグは、文字としてそのまま出す" do
    DayNote.create!(work_date: @date, body: "<script>alert(1)</script>", user_email: "one@example.com")
    sign_in_as users(:one)

    get records_path(date: @date)
    assert_includes response.body, "&lt;script&gt;alert(1)&lt;/script&gt;"
    assert_not_includes response.body, "<script>alert(1)</script>"
  end

  test "最初に開くと、上の帯と同じ今日を出し、まだ記録になっていないことを1行で知らせる" do
    record_slot(@group, @tanaka, "13:00", "14:00", date: Date.current, post: @gate)
    sign_in_as users(:one)

    travel_to(at_time(Date.current, "12:00")) { get records_path }
    assert_response :success
    assert_select "input#date[value=?]", Date.current.iso8601
    assert_select ".work-date-current", text: /#{Date.current.month}月#{Date.current.day}日/
    assert_match(/今日の分は、勤務が終わってから記録になります（(翌日 )?\d{1,2}:\d{2}ごろ）。それまでは今の時間割を出しています/, response.body)
    assert_match "田中（R002）", response.body
  end

  test "日付を選んだら、その日を出す(上の帯が今日でも)" do
    sign_in_as users(:one)
    get records_path(date: @date)
    assert_select "input#date[value=?]", @date.iso8601
    assert_match "記録済み", response.body
    assert_no_match "今日の分は", response.body
  end

  test "上の帯で次の日を選んでいても、記録は今日までなので今日を出す" do
    sign_in_as users(:one)
    patch work_date_path, params: { shift: "next" }
    get records_path
    assert_select "input#date[value=?]", Date.current.iso8601
  end

  test "夜勤の最中に開くと、上の帯と同じ「いま動いている夜勤」の日(前の日)を出す" do
    # setup の記録の日(@date)と重ならない日にして、その翌日の夜中に開く
    night_date = Date.current + 10
    travel_to Time.zone.local(night_date.year, night_date.month, night_date.day) + 1.day + 150.minutes
    night = record_group("記録の夜勤", start_at: "22:00", end_at: "06:00")
    record_slot(night, @tanaka, "22:00", "23:00", date: night_date, post: @gate)
    record_slot(night, @tanaka, "02:00", "03:00", date: night_date, post: @gate, next_day: true)
    sign_in_as users(:one)

    get records_path
    assert_select ".work-date-current", text: /#{night_date.month}月#{night_date.day}日/
    assert_select "input#date[value=?]", night_date.iso8601
    assert_match(/いま動いている夜勤の分は、勤務が終わってから記録になります（翌日 \d{1,2}:\d{2}ごろ）/, response.body)
  end
end
