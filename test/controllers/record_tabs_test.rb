require "test_helper"

# 「記録」1つにまとめた画面(2026-11-26。RecordsHelper#record_tabs)。
# 書く場所が3つ(その日のメモ・トラブル報告・スタッフからの報告)あったのを、帯の「記録」の中のタブで行き来する。
# 見られる人の決まり(責任者・管理者)は、それぞれの画面のまま
class RecordTabsTest < ActionDispatch::IntegrationTest
  def report_in(site, **attrs)
    Current.set(site:) { StaffReport.create!(body: "報告", **attrs) }
  end

  test "上の帯は「記録」だけで、「トラブル報告」は帯に出さない" do
    sign_in_as users(:one)
    get rotation_path
    assert_select ".navbar a.nav-link[href=?]", records_path, text: "記録"
    assert_select ".navbar a.nav-link", text: "トラブル報告", count: 0
  end

  test "記録の画面に4つのタブが出て、今いるタブに印が付く" do
    sign_in_as users(:one)
    get records_path
    assert_response :success
    assert_select ".record-tabs a.record-tab", 4
    assert_select ".record-tabs a.record-tab.is-current[aria-current=page]", text: "時間割の記録"
    assert_select ".record-tabs a[href=?]", trouble_reports_path, text: /トラブル報告/
    assert_select ".record-tabs a[href=?]", staff_reports_path, text: /スタッフからの報告/

    [ [ trouble_reports_path, "トラブル報告" ], [ staff_reports_path, "スタッフからの報告" ],
      [ records_path(tab: "notes"), "その日のメモ" ] ].each do |path, label|
      get path
      assert_response :success, path
      assert_select ".record-tabs a.record-tab.is-current", { text: /#{label}/ }, path
      assert_select ".navbar a.nav-link.nav-link-active", { text: "記録" }, path
    end
  end

  test "スタッフからの報告の未確認の数を、タブに出す" do
    report_in(sites(:one))
    report_in(sites(:one)).check!(users(:one))
    sign_in_as users(:one)
    get records_path
    assert_select ".record-tabs a[href=?] .record-tab-count", staff_reports_path, text: "未確認 1"
  end

  test "その日のメモのタブで、メモを読んで書き足せ、書いたらこのタブに戻る" do
    date = Date.current
    DayNote.create!(work_date: date, body: "朝の搬入が遅れた", user_email: "one@example.com")
    sign_in_as users(:two) # 現場の責任者も書ける

    get records_path(tab: "notes", date:)
    assert_response :success
    assert_select "h1", "その日のメモ"
    assert_match "朝の搬入が遅れた", response.body
    assert_select "form[action=?] textarea[name=?]", day_notes_path, "day_note[body]"

    back = records_path(tab: "notes", date:)
    post day_notes_path, params: { day_note: { work_date: date, body: "13時に正面ゲートで落とし物" }, return_to: back }
    assert_redirected_to back
    follow_redirect!
    assert_match "13時に正面ゲートで落とし物", response.body
  end

  test "時間割の記録のタブでは、メモは読むだけ(印刷にも出る)。書くのはその日のメモのタブ" do
    date = Date.current
    DayNote.create!(work_date: date, body: "記録で読むメモ", user_email: "one@example.com")
    sign_in_as users(:one)
    get records_path(date:)
    assert_match "記録で読むメモ", response.body
    assert_select ".day-notes form[action=?]", day_notes_path, 0
    assert_select ".day-notes a[href=?]", records_path(tab: "notes", date:), text: /メモを書き足す/
  end

  test "その日のメモのタブは、上の帯で明日を選んでいれば明日まで選べる(記録のタブは今日まで)" do
    sign_in_as users(:one)
    patch work_date_path, params: { shift: "next" }
    tomorrow = Date.current + 1

    get records_path(tab: "notes")
    assert_select "input[name=date][value=?][max=?]", tomorrow.iso8601, tomorrow.iso8601
    get records_path
    assert_select "input[name=date][value=?]", Date.current.iso8601
  end

  test "ほかの現場のメモ・報告は、記録のタブに出ない" do
    other = Site.create!(organization: organizations(:one), name: "記録の別現場")
    Current.set(site: other) { DayNote.create!(work_date: Date.current, body: "別現場のメモ", user_email: "one@example.com") }
    report_in(other)
    sign_in_as users(:one)
    get records_path(tab: "notes")
    assert_no_match "別現場のメモ", response.body
    assert_select ".record-tabs a[href=?] .record-tab-count", staff_reports_path, 0
  end
end
