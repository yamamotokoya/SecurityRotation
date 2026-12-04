require "test_helper"

# スタッフ一覧で、チェックを付けた人をまとめて出勤にする
class BulkAttendanceTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  def attending?(staff) = Staff.attending_on(Date.current).exists?(staff.id)

  test "選んだ人をまとめて出勤にし、元の画面に戻る" do
    post attend_staffs_url, params: { staff_ids: [ staffs(:one).id, staffs(:two).id ] }, headers: { "Referer" => staffs_url(sort: "grade") }

    assert_redirected_to staffs_url(sort: "grade")
    assert attending?(staffs(:one))
    assert attending?(staffs(:two))
    assert_match "『出勤』にしました", flash[:notice]
  end

  test "誰も選ばずに押すと、選ぶよう伝える" do
    post attend_staffs_url
    assert_equal "出勤にする人を選んでください。", flash[:alert]
  end

  test "すでに出勤の人を選んでも二重にはならない" do
    staffs(:one).work_histories.create!(work_date: Date.current)

    assert_difference("WorkHistory.count", 1) do
      post attend_staffs_url, params: { staff_ids: [ staffs(:one).id, staffs(:two).id ] }
    end
  end

  test "ほかの現場の人は出勤にできない" do
    other = Current.set(site: sites(:two)) { Staff.create!(employee_number: "Z9", name: "よその人") }

    assert_no_difference("WorkHistory.unscoped.count") do
      post attend_staffs_url, params: { staff_ids: [ other.id ] }
    end
  end

  test "同じ日にほかの現場でも出勤になっている人がいれば知らせる" do
    staffs(:one).site_staffs.create!(site: sites(:two))
    WorkHistory.create!(staff: staffs(:one), site: sites(:two), work_date: Date.current)

    post attend_staffs_url, params: { staff_ids: [ staffs(:one).id ] }
    assert_match "現場2", flash[:alert]
  end

  test "一覧では、休みの人にだけチェック欄が出る" do
    staffs(:one).work_histories.create!(work_date: Date.current)
    get staffs_url

    assert_select "input[type=checkbox][form=bulk-attend-form][value=?]", staffs(:two).id.to_s
    assert_select "input[type=checkbox][form=bulk-attend-form][value=?]", staffs(:one).id.to_s, count: 0
    assert_select "form#bulk-attend-form[action=?]", attend_staffs_path
  end

  # 2026-12-04 本番の画面の見直し 14: スイッチ(すぐ保存)とチェック(まとめて)の使い分けを一言で。まとめては確かめてから
  test "出勤登録の上に使い分けの一言があり、まとめて出勤にする前に確認を出す" do
    get staffs_url

    assert_select ".day-posts-lead", text: /スイッチは押すとすぐ保存されます。休みの人をまとめて出勤にするときは、チェックを付けて/
    assert_select "form#bulk-attend-form[data-turbo-confirm=?]", "チェックを付けた人を出勤にします。よろしいですか？"
    assert_select ".attendance-card[data-bulk-select-confirm-value=?]", "%{count}人を出勤にします。よろしいですか？"
  end
end
