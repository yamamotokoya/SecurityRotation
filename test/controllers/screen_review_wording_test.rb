require "test_helper"

# 本番の画面の見直し(2026-12-04)で直した、言葉と表示の手直し
class ScreenReviewWordingTest < ActionDispatch::IntegrationTest
  include RecordTestHelper

  setup do
    sign_in_as users(:one)
  end

  test "日付の帯(前の日・次の日・日付選び)は、日付で中身が変わる画面だけに出し、現場は日付と関係ない画面にも出す" do
    [ staffs_url, posts_url, rotation_url, board_rotation_groups_url, records_url ].each do |url|
      get url
      assert_select ".work-date-controls", 1, "#{url} には日付を出す"
    end
    [ manage_staffs_url, manage_posts_url, rotation_groups_url, organization_url, help_url ].each do |url|
      get url
      assert_response :success
      assert_select ".work-date-controls", 0, "#{url} には日付を出さない"
      assert_select ".work-date-bar .work-site", 1, "#{url} にも現場は出す"
    end
  end

  test "日付を出さない画面でも、今日以外を選んでいるときは「◯月◯日を選んでいます」と知らせる(保存がその日の時間割に効くため)" do
    patch work_date_url, params: { shift: "next" }
    get rotation_groups_url
    assert_select ".work-date-bar .pill-warn", text: /を選んでいます/
    assert_select "form.work-date-today", 1
    patch work_date_url, params: { shift: "today" }
    get rotation_groups_url
    assert_select ".work-date-bar .pill-warn", 0
  end

  test "時間割の案内は、見ているときと編集中の両方の言い方を持ち、画面の状態で片方だけ出す" do
    users(:one).update!(onboarding_dismissed_at: nil)
    get board_rotation_groups_url
    assert_select ".page-subtitle .edit-state-viewing", text: /［編集する］を押すと/
    assert_select ".page-subtitle .edit-state-editing", text: /終わったら［編集を終える］を押します/
    assert_select ".onboarding-hint .edit-state-viewing", text: /［編集する］を押して/
    assert_select ".onboarding-hint .edit-state-editing", text: /今は編集中です/
  end

  test "手動で固定した評価の札には印を付け、凡例に「日数で変わりません」と書く" do
    fixed = Staff.create!(name: "固定の人")
    fixed.update!(grade_override: "A")
    Staff.create!(name: "自動の人")
    get staffs_url
    assert_select "#staff_#{fixed.id} .grade-badge-manual[title*='手動で固定']", text: /A/
    assert_select ".attendance-row .grade-badge-manual", 1
    assert_select ".grade-legend-box .grade-legend", text: /手動で固定した評価は日数で変わりません/
  end

  test "ローテーションの一覧の必要人数に、数え方を添える" do
    RotationGroup.create!(name: "数え方の班", start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    get rotation_groups_url
    assert_select ".rotation-count-note", text: /休憩回しの人は入りません/
  end

  test "出勤登録の必要人数に、休憩回しの人は入らないと添える" do
    Post.create!(name: "数え方の門", required_count: 1, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: Date.current) }
    get staffs_url
    assert_select ".daily-plan-count-note", text: /休憩回しの人は入らない/
  end

  test "変更の記録: 時間割を作ったときの分は1行に畳み、誰の操作か分からないものは「不明」と出す" do
    ScheduleChangeLog.create!(work_date: Date.current, summary: "配置と時間割の一括作成", user_email: "one@example.com",
                              details: [ "08:00〜08:30 正門: 鈴木 が入る", "08:00〜08:30 東門: 田中 が入る" ], details_omitted: 3)
    ScheduleChangeLog.create!(work_date: Date.current, summary: "名札の入れ替え", user_email: "one@example.com",
                              details: [ "10:00〜10:30 正門: 鈴木 → 田中" ], details_omitted: 0)
    ScheduleChangeLog.create!(work_date: Date.current, summary: "名札の入れ替え", details: [ "11:00〜11:30 正門: 田中 → 鈴木" ], details_omitted: 0)

    get records_url
    assert_select "details.record-change-fold", 1
    assert_select "details.record-change-fold summary", text: /配置と時間割の一括作成（5コマ・one@example.com）/
    assert_select "details.record-change-fold .record-change-details li", text: "08:00〜08:30 正門: 鈴木 が入る"
    assert_select ".record-change-list > li > p.record-change-head", text: /名札の入れ替え（one@example.com）/
    assert_select ".record-change-list > li > p.record-change-head", text: /名札の入れ替え（不明）/
  end

  test "数字の画面の割合は「上の段の◯%」と書く" do
    users(:one).update!(operator: true)
    get funnel_url
    assert_response :success
    assert_no_match(/1つ前/, response.body)
  end

  test "スタッフの登録: 所属先に例と空欄でよいこと、社員番号に同じ人として扱われることを添える" do
    get new_staff_url
    assert_select "label[for=staff_branch_name]", text: "所属先（例: 東京支社・協力会社の名前）"
    assert_select "#staff_branch_name[aria-describedby=staff-branch-help]"
    assert_select "#staff-branch-help", text: /空欄でもかまいません/
    assert_select "label[for=staff_employee_number]", text: "社員番号（なくてもよい）"
    assert_select "#staff_employee_number[aria-describedby=staff-employee-number-help]"
    assert_select "#staff-employee-number-help", text: /同じ社員番号（と同じ氏名）で登録すると同じ人として扱われ、資格と「同じ日にほかの現場でも出勤」の知らせがつながります/
    assert_select "#staff-employee-number-help", text: /社員番号が無いと、別の人として登録されます/
  end

  test "配置場所の登録: 必要な時間と休憩の時間の見出しを言い分け、夜勤の時刻の扱いを添える" do
    get new_post_url
    assert_select "#post-need-time-label", text: "必要な時間（この配置場所に人が要る時間・なくてもよい）"
    assert_select "#post-break-time-label", text: "休憩の時間（交代なしの配置の人が休む時間・なくてもよい）"
    assert_select ".post-night-note", text: /終わりが始まりより前なら次の日の時刻として扱います（例: 22:00〜02:00 は翌2:00まで）/
  end

  test "押すとすぐ保存されるスイッチに「保存しました」の印を付け、読み上げ用の表示を1つ出す" do
    Staff.create!(name: "スイッチの人")
    Post.create!(name: "スイッチの門", required_count: 1, rotation_type: "single_post")
    get staffs_url
    assert_select ".save-toast[data-controller=save-toast][aria-live=polite][role=status]", 1
    assert_select ".save-toast [data-save-toast-target=text]", 1
    assert_select "form.day-switch-form[data-save-toast] button.attendance-switch"
    get posts_url
    assert_select "form.day-switch-form[data-save-toast] button.day-switch"
  end

  test "配置の画面: ［配置を自動で組み直す］と［この配置で時間割を再作成する］の違いを、両方の近くに書く" do
    RotationGroup.create!(name: "正門・東口", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("12:00"), slot_duration_minutes: 60)
    Post.create!(name: "正門", rotation_type: "multi_post", rotation_group_code: "正門・東口", base_post: true)
    Post.create!(name: "東口", rotation_type: "multi_post", rotation_group_code: "正門・東口", base_post: true)
    2.times { |i| Staff.create!(name: "出勤#{i}", employee_number: "出勤#{i}").work_histories.create!(work_date: Date.current) }
    post daily_plan_rotation_url, params: { policy: "standard" }
    get rotation_url

    assert_select "details#step3 .redo-plan-help", text: /人の割り振りから自動でやり直し、時間割も作り直します。手動で直した配置と、時間割で変えたマスは消えます/
    assert_select "details#step3 .redo-plan-help", text: /［この配置で時間割を再作成する］/
    assert_select "#make-schedule .make-schedule-help", text: /のまま、ローテーションごとに交代と休憩の時間割だけを作り直します。時間割で変えたマスは残ります/
    assert_select "#make-schedule .make-schedule-help", text: /［配置を自動で組み直す］/
  end
end
