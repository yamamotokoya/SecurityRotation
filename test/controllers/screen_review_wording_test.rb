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
    [ manage_staffs_url, manage_posts_url, rotation_groups_url, qualifications_url, organization_url, help_url ].each do |url|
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
end
