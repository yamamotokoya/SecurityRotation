require "test_helper"

# 出勤登録の［前の日と同じ人を出勤にする］(StaffsController#attend_previous。2026-12-11)
class PreviousDayAttendanceTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    WorkHistory.unscoped.delete_all
  end

  def attending?(staff, date = Date.current) = WorkHistory.unscoped.exists?(staff:, work_date: date, site: sites(:one))
  def work!(staff, date) = WorkHistory.create!(staff:, site: sites(:one), work_date: date)

  test "直近で出勤のあった日(休みの日をはさんでも)の人を、この日の出勤にする" do
    work!(staffs(:one), Date.current - 3)
    work!(staffs(:two), Date.current - 3)
    work!(staffs(:one), Date.current - 5)

    assert_difference("WorkHistory.count", 2) do
      post attend_previous_staffs_url, headers: { "Referer" => staffs_url }
    end
    assert_redirected_to staffs_url
    assert attending?(staffs(:one))
    assert attending?(staffs(:two))
    assert_match "と同じ2人を", flash[:notice]
    assert_match "スイッチを押して休みに", flash[:notice]
  end

  test "この日にすでに出勤の人はそのままで、まだの人だけ足す" do
    work!(staffs(:one), Date.current - 1)
    work!(staffs(:two), Date.current - 1)
    work!(staffs(:one), Date.current)

    assert_difference("WorkHistory.count", 1) { post attend_previous_staffs_url }
    assert attending?(staffs(:two))
  end

  test "前に出勤した日が無ければ、何もせずに知らせる" do
    assert_no_difference("WorkHistory.count") { post attend_previous_staffs_url }
    assert_match "前に出勤した日が見つかりません", flash[:alert]
  end

  test "ほかの現場の出勤や、次の日より後の出勤は「前の日」に数えない" do
    staffs(:two).site_staffs.create!(site: sites(:two))
    WorkHistory.create!(staff: staffs(:two), site: sites(:two), work_date: Date.current - 1)
    work!(staffs(:one), Date.current + 1)

    assert_no_difference("WorkHistory.unscoped.count") { post attend_previous_staffs_url }
    assert_match "前に出勤した日が見つかりません", flash[:alert]
  end

  test "無料プランの上限を超えるときは、1人も付けずに上限の案内を出す" do
    organizations(:one).update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: nil)
    (Organization::FREE_ATTENDANCE_LIMIT + 1).times do |i|
      work!(Staff.create!(name: "前日#{i}", employee_number: "P#{i}"), Date.current - 1)
    end

    assert_no_difference("WorkHistory.count") { post attend_previous_staffs_url }
    assert_match "上限を超えます", flash[:alert]
    assert_equal AttendanceLimit::PLAN_GUIDE, flash[:plan_guide]
  end

  test "出勤がまだ0人の日だけ、前の日の人数を入れたボタンを出す。オレンジのボタンは増やさない" do
    work!(staffs(:one), Date.current - 2)
    work!(staffs(:two), Date.current - 2)

    get staffs_url
    assert_select ".previous-attendance form[action=?]", attend_previous_staffs_path do
      assert_select "button.btn-outline", text: /前の日と同じ人を出勤にする（2人）/
      assert_select ".btn-primary", count: 0
    end

    work!(staffs(:one), Date.current)
    get staffs_url
    assert_select ".previous-attendance", count: 0
  end

  test "前に出勤した日が無ければ、ボタンを出さない" do
    get staffs_url
    assert_select ".previous-attendance", count: 0
  end

  test "上限を超える人数なら、ボタンの代わりに上限の一文を出す" do
    organizations(:one).update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: nil)
    (Organization::FREE_ATTENDANCE_LIMIT + 1).times do |i|
      work!(Staff.create!(name: "前日#{i}", employee_number: "P#{i}"), Date.current - 1)
    end

    get staffs_url
    assert_select ".previous-attendance form", count: 0
    assert_select ".previous-attendance-limit", text: /無料プランで出勤にできるのは/
  end
end
