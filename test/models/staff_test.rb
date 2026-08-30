require "test_helper"

class StaffTest < ActiveSupport::TestCase
  test "upsert_from_roster_row! creates a staff and marks today's attendance" do
    staff = Staff.upsert_from_roster_row!(employee_number: "7001", name: "名簿太郎", branch_name: "名簿支社")

    assert staff.persisted?
    assert_equal "名簿太郎", staff.name
    assert_equal "名簿支社", staff.branch_name
    assert_equal "応援", staff.staff_type
    assert staff.work_histories.exists?(work_date: Date.today)
  end

  test "upsert_from_roster_row! updates an existing staff instead of duplicating" do
    existing = staffs(:one)
    existing.update!(employee_number: "7002")

    assert_no_difference("Staff.count") do
      Staff.upsert_from_roster_row!(employee_number: "7002", name: "更新後太郎", branch_name: nil)
    end

    assert_equal "更新後太郎", existing.reload.name
  end

  test "upsert_from_roster_row! returns nil and does nothing without an employee_number" do
    assert_no_difference("Staff.count") do
      result = Staff.upsert_from_roster_row!(employee_number: nil, name: "空太郎")
      assert_nil result
    end
  end
end
