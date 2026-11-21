require "test_helper"
require "csv"

class RecordExportsControllerTest < ActionDispatch::IntegrationTest
  include RecordTestHelper

  setup do
    travel_to Time.zone.local(2026, 11, 12, 20, 0)
    @organization = organizations(:one)
    @organization.update!(plan: "corporate")
    @day1 = Date.new(2026, 11, 2) # 月
    @day2 = Date.new(2026, 11, 3) # 火

    @group = record_group("A班")
    @gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post")
    @east = Post.create!(name: "東門", required_count: 1, rotation_type: "single_post")
    @suzuki = Staff.create!(name: "鈴木", employee_number: "R001", staff_type: "社員", branch_name: "上野支社")
    @tanaka = Staff.create!(name: "田中", employee_number: "R002", staff_type: "アルバイト", branch_name: "新宿支社")
    @yamada = Staff.create!(name: "山田", employee_number: "R003")
    record_slot(@group, @tanaka, "10:00", "11:00", date: @day1, post: @gate)
    record_slot(@group, @suzuki, "09:00", "10:00", date: @day1, post: @gate)
    record_slot(@group, @tanaka, "09:00", "10:00", date: @day1, post: @east)
    record_slot(@group, @suzuki, "10:00", "11:00", date: @day1, type: :rest)
    ScheduleRecorder.new(sites(:one)).record!(@day1)
    # 11/3 はまだ書き写していない(今の時間割を出す)
    record_slot(@group, @suzuki, "09:00", "10:00", date: @day2, post: @east)

    [ @day1, @day2 ].each { |d| WorkHistory.create!(staff: @suzuki, work_date: d) }
    WorkHistory.create!(staff: @tanaka, work_date: @day1)
    WorkHistory.create!(staff: @yamada, work_date: Date.new(2026, 10, 31)) # 期間の外
  end

  def export(kind, from: "2026-11-01", to: "2026-11-12")
    get record_export_path(kind:, from:, to:)
  end

  def rows = CSV.parse(response.body.delete_prefix("﻿"))

  test "時間割の記録: 1行1コマで、日付 → 時間 → 配置場所の順。休憩も区分で分かる" do
    sign_in_as users(:one)
    export("schedule")
    assert_response :success

    assert_equal %w[日付 曜日 現場 ローテーション 開始 終了 区分 配置場所 氏名 社員番号 開始日時 終了日時], rows.first
    assert_equal [
      [ "2026/11/02", "月", "現場1", "A班", "09:00", "10:00", "持ち場", "東門", "田中", "R002", "2026/11/02 09:00", "2026/11/02 10:00" ],
      [ "2026/11/02", "月", "現場1", "A班", "09:00", "10:00", "持ち場", "正面ゲート", "鈴木", "R001", "2026/11/02 09:00", "2026/11/02 10:00" ],
      [ "2026/11/02", "月", "現場1", "A班", "10:00", "11:00", "持ち場", "正面ゲート", "田中", "R002", "2026/11/02 10:00", "2026/11/02 11:00" ],
      [ "2026/11/02", "月", "現場1", "A班", "10:00", "11:00", "休憩", nil, "鈴木", "R001", "2026/11/02 10:00", "2026/11/02 11:00" ],
      [ "2026/11/03", "火", "現場1", "A班", "09:00", "10:00", "持ち場", "東門", "鈴木", "R001", "2026/11/03 09:00", "2026/11/03 10:00" ]
    ], rows.drop(1).reject { |r| r[3] != "A班" }
  end

  test "書き写したあとで時間割を作り直しても、書き写したときの記録を出す" do
    @group.slots_on(@day1).delete_all
    sign_in_as users(:one)
    export("schedule", from: "2026-11-02", to: "2026-11-02")
    assert_equal 4, rows.drop(1).count { |r| r[3] == "A班" }
  end

  test "出勤の一覧: 1行1人・出勤日数と日付ごとの○。期間内に出ていない人は出さない" do
    sign_in_as users(:one)
    export("attendance", from: "2026-11-01", to: "2026-11-03")
    assert_response :success

    assert_equal %w[社員番号 氏名 区分 所属先 在籍 退職日 出勤日数 11/1(日) 11/2(月) 11/3(火)], rows.first
    assert_equal [
      [ "R001", "鈴木", "社員", "上野支社", "在籍", nil, "2", nil, "○", "○" ],
      [ "R002", "田中", "アルバイト", "新宿支社", "在籍", nil, "1", nil, "○", nil ]
    ], rows.drop(1)
  end

  test "出勤の一覧: 名簿から消した人も、退職日つきで在籍の人のあとに出る" do
    Current.set(site: nil) { @suzuki.destroy_from_roster!(reason: "retired", retired_on: @day2) }
    early = Staff.create!(name: "早川", employee_number: "R000")
    WorkHistory.create!(staff: early, work_date: @day2)
    sign_in_as users(:one)
    export("attendance", from: "2026-11-01", to: "2026-11-03")

    assert_equal [
      [ "R000", "早川", nil, nil, "在籍", nil, "1", nil, nil, "○" ],
      [ "R002", "田中", "アルバイト", "新宿支社", "在籍", nil, "1", nil, "○", nil ],
      [ "R001", "鈴木", "社員", "上野支社", "退職", "2026/11/03", "2", nil, "○", "○" ]
    ], rows.drop(1)
  end

  test "出勤の一覧: 同じ社員番号で入れ直した人は、在籍と退職の2行に分かれる" do
    Current.set(site: nil) { @suzuki.destroy_from_roster!(reason: "retired", retired_on: @day1) }
    again = Staff.create!(name: "鈴木", employee_number: "R001", staff_type: "社員", branch_name: "上野支社")
    WorkHistory.create!(staff: again, work_date: @day2)
    sign_in_as users(:one)
    export("attendance", from: "2026-11-01", to: "2026-11-03")

    assert_equal [
      [ "R001", "鈴木", "社員", "上野支社", "在籍", nil, "1", nil, nil, "○" ],
      [ "R002", "田中", "アルバイト", "新宿支社", "在籍", nil, "1", nil, "○", nil ],
      [ "R001", "鈴木", "社員", "上野支社", "退職", "2026/11/02", "1", nil, "○", nil ]
    ], rows.drop(1)
  end

  test "ほかの現場・ほかの会社の分は入らない" do
    Current.set(site: sites(:two)) do
      group = record_group("二の班")
      post = Post.create!(name: "二の門", required_count: 1, rotation_type: "single_post")
      record_slot(group, @tanaka, "09:00", "10:00", date: @day1, post:)
      ScheduleRecorder.new(sites(:two)).record!(@day1)
      WorkHistory.create!(staff: @yamada, work_date: @day1)
      leaver = Staff.create!(name: "二の退職者", employee_number: "T001")
      WorkHistory.create!(staff: leaver, work_date: @day1)
      Current.set(site: nil) { leaver.destroy_from_roster!(reason: "retired") }
    end
    Current.set(site: sites(:other)) do
      group = record_group("別会社の班")
      outsider = Staff.create!(name: "別会社の人", employee_number: "X001")
      post = Post.create!(name: "別会社の門", required_count: 1, rotation_type: "single_post")
      record_slot(group, outsider, "09:00", "10:00", date: @day1, post:)
      ScheduleRecorder.new(sites(:other)).record!(@day1)
      WorkHistory.create!(staff: outsider, work_date: @day1)
      outsider_leaver = Staff.create!(name: "別会社の退職者", employee_number: "X002")
      WorkHistory.create!(staff: outsider_leaver, work_date: @day1)
      Current.set(site: nil) { outsider_leaver.destroy_from_roster!(reason: "retired") }
    end
    sign_in_as users(:one)

    export("schedule")
    body = response.body
    assert_no_match(/二の班|二の門|別会社/, body)
    assert(rows.drop(1).all? { |r| r[2] == "現場1" })

    export("attendance")
    assert_no_match(/山田|別会社の人|X001|退職者|T001|X002|退職/, response.body.lines.drop(1).join)
    assert_equal %w[R001 R002], rows.drop(1).map(&:first)
  end

  test "別の現場を選んでいるときは、その現場の分だけ" do
    Current.set(site: sites(:two)) do
      WorkHistory.create!(staff: @yamada, work_date: @day1)
    end
    sign_in_as users(:one), site: sites(:two)
    export("attendance")
    assert_equal [ "R003" ], rows.drop(1).map(&:first)
    assert_match "rotepon_%E5%87%BA%E5%8B%A4_%E7%8F%BE%E5%A0%B42_20261101-20261112.csv", response.headers["Content-Disposition"]
  end

  test "BOM 付きの UTF-8 で、日本語のファイル名を付ける" do
    sign_in_as users(:one)
    export("schedule")
    assert response.body.start_with?("﻿")
    assert_match "text/csv", response.media_type
    disposition = response.headers["Content-Disposition"]
    assert_match "attachment", disposition
    assert_match "filename*=UTF-8''#{ERB::Util.url_encode('rotepon_時間割_現場1_20261101-20261112.csv')}", disposition
  end

  test "= + - @ で始まる名前・配置場所名は、式にならないよう先頭に ' を付ける" do
    evil = Staff.create!(name: "=HYPERLINK(\"http://x\")", employee_number: "R009")
    post = Post.create!(name: "@SUM(1)", required_count: 1, rotation_type: "single_post")
    record_slot(@group, evil, "12:00", "13:00", date: @day2, post:)
    WorkHistory.create!(staff: evil, work_date: @day2)
    sign_in_as users(:one)

    export("schedule")
    row = rows.find { |r| r[9] == "R009" }
    assert_equal [ "'@SUM(1)", "'=HYPERLINK(\"http://x\")" ], row.values_at(7, 8)

    export("attendance")
    assert_equal "'=HYPERLINK(\"http://x\")", rows.find { |r| r[0] == "R009" }[1]
  end

  test "complimentary でも書き出せ、会社の管理者でない現場の責任者も書き出せる" do
    @organization.update!(plan: "complimentary")
    sign_in_as users(:two)
    export("attendance")
    assert_response :success
  end

  test "個人プランのお試し中は書き出せる。お試しのあと(支払い中・無料)は書き出せず、案内つきで記録の画面へ戻す" do
    sign_in_as users(:one)
    @organization.update!(plan: "personal", trial_ends_at: 10.days.from_now, subscription_status: nil)
    export("attendance")
    assert_response :success
    assert_equal "text/csv", response.media_type
    {
      "支払い中" => { trial_ends_at: 1.day.ago, subscription_status: "active" },
      "無料" => { trial_ends_at: 1.day.ago, subscription_status: nil }
    }.each do |label, attrs|
      @organization.update!(plan: "personal", **attrs)
      %w[schedule attendance].each do |kind|
        export(kind)
        assert_redirected_to records_path, label
        assert_equal "CSV の書き出しは法人プランで使えます。記録はこの画面で今まで通り見られます。", flash[:alert], label
        assert_equal "csv", flash[:plan_guide], label
        assert_not_equal "text/csv", response.media_type, label
      end
    end
  end

  test "期間のまちがいは、記録の画面にエラーを出し、入れた期間を残す" do
    sign_in_as users(:one)
    {
      [ "2026-11-05", "2026-11-04" ] => "終了日は開始日と同じ日か、そのあとの日にしてください。",
      [ "2026-11-01", "2026-11-13" ] => "終了日は今日（11月12日）までにしてください。",
      [ "2025-11-11", "2026-11-12" ] => "期間は1年（366日）までにしてください。",
      [ "", "2026-11-12" ] => "期間の開始日と終了日を入れてください。",
      [ "abc", "2026-11-12" ] => "期間の開始日と終了日を入れてください。"
    }.each do |(from, to), message|
      export("schedule", from:, to:)
      assert_redirected_to records_path(export_from: from.presence, export_to: to), message
      assert_equal message, flash[:alert]
    end

    # 366日ちょうどは書き出せる
    export("schedule", from: "2025-11-12", to: "2026-11-12")
    assert_response :success
  end

  test "書き出すものが分からなければ戻す" do
    sign_in_as users(:one)
    export("staffs")
    assert_redirected_to records_path(export_from: "2026-11-01", export_to: "2026-11-12")
  end

  test "ログインしていなければ書き出せない" do
    export("schedule")
    assert_redirected_to new_session_path
  end

  # ---- 記録の画面のカード ----

  test "法人では、期間(既定は今月の1日〜今日)と2つのボタンを出す" do
    sign_in_as users(:one)
    get records_path
    assert_select "#csv-export .card-title", text: "CSV で書き出す"
    assert_select "#csv-export input[name=from][value='2026-11-01']"
    assert_select "#csv-export input[name=to][value='2026-11-12']"
    assert_select "#csv-export button[name=kind][value=schedule]", text: "時間割の記録"
    assert_select "#csv-export button[name=kind][value=attendance]", text: "出勤の一覧"
    assert_select "#csv-export", text: /名簿から退職として削除した人は「退職」として出ます（同じ日に削除して登録し直した人は、その日が在籍と退職の2行に出ます）/
    assert_select "#csv-export .btn-primary", count: 0
  end

  test "エラーで戻ったときは入れた期間を残す" do
    sign_in_as users(:one)
    get records_path(export_from: "2026-10-01", export_to: "2026-10-31")
    assert_select "#csv-export input[name=from][value='2026-10-01']"
    assert_select "#csv-export input[name=to][value='2026-10-31']"
  end

  test "個人プランでは、ボタンの代わりに法人プランの案内を出す(記録を見られない日でも)" do
    @organization.update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: nil)
    sign_in_as users(:one)
    get records_path(date: "2026-10-01")
    assert_select "#csv-export button", count: 0
    assert_select "#csv-export", text: /CSV の書き出し（日報用の時間割・出勤の一覧）は法人プランで使えます/
    assert_select "#csv-export .plan-guide[data-plan-guide=csv]" # ボタンの組は上の「見られない日」の案内に1つだけ
    assert_select "a[href=?]", apply_path(type: "corporate"), count: 1
  end

  test "とても長い日付の文字列を渡しても落ちずに、期間の案内を出す" do
    sign_in_as users(:one)
    get record_export_path(kind: "schedule", from: "1" * 200, to: Date.current.iso8601)
    assert_redirected_to %r{/records}
    assert_equal "期間の開始日と終了日を入れてください。", flash[:alert]
  end
end
