require "test_helper"

class StaffTest < ActiveSupport::TestCase
  test "upsert_from_roster_row! creates a staff and marks today's attendance" do
    staff = Staff.upsert_from_roster_row!(employee_number: "7001", name: "名簿太郎", branch_name: "名簿支社")

    assert staff.persisted?
    assert_equal "名簿太郎", staff.name
    assert_equal "名簿支社", staff.branch_name
    assert_equal "アルバイト", staff.staff_type
    assert staff.work_histories.exists?(work_date: Date.current)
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

  test "employee_number must be unique" do
    staffs(:one).update!(employee_number: "7003")
    duplicate = Staff.new(employee_number: "7003", name: "重複太郎")

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:employee_number], "has already been taken"
  end

  test "multiple staffs may have a blank employee_number" do
    assert_difference("Staff.count", 2) do
      Staff.create!(name: "未登録太郎", employee_number: "")
      Staff.create!(name: "未登録花子", employee_number: nil)
    end
  end

  test "attending_on only returns staffs with a work history on that date" do
    attending = staffs(:one)
    attending.work_histories.create!(work_date: Date.current)
    not_attending = staffs(:two)

    result = Staff.attending_on(Date.current)

    assert_includes result, attending
    assert_not_includes result, not_attending
  end

  test "attending_and_unassigned_on only returns attending staffs with no rotation group" do
    unassigned = Staff.create!(name: "検証未配属", employee_number: "unassigned-verify-1")
    unassigned.work_histories.create!(work_date: Date.current)

    assigned = Staff.create!(name: "検証配属済", employee_number: "unassigned-verify-2")
    assigned.work_histories.create!(work_date: Date.current)
    post = Post.create!(name: "検証未配属用ポスト", required_count: 1, rotation_type: "single_post")
    group = RotationGroup.create!(
      name: "検証未配属用グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30
    )
    group.post_ids = [ post.id ]
    group.staff_ids = [ assigned.id ]

    result = Staff.attending_and_unassigned_on(Date.current)

    assert_includes result, unassigned
    assert_not_includes result, assigned
  end

  test "employee numbers typed in full-width are saved in half-width" do
    staff = Staff.create!(employee_number: "　ＡＢ１２３－４ー５−６ ", name: "全角太郎")

    assert_equal "AB123-4-5-6", staff.reload.employee_number
  end

  test "a blank employee number is saved as nil, and finding by a full-width number finds the half-width one" do
    assert_nil Staff.create!(employee_number: "　", name: "番号なし").employee_number

    staff = Staff.create!(employee_number: "9001", name: "半角花子")
    assert_equal staff, Staff.find_by(employee_number: "９００１")
  end

  test "a full-width number cannot duplicate the same half-width number" do
    Staff.create!(employee_number: "9002", name: "一人目")
    duplicate = Staff.new(employee_number: "９００２", name: "二人目")

    assert_not duplicate.valid?
  end

  test "the roster import treats a full-width number as the same person" do
    staff = Staff.create!(employee_number: "9003", name: "名簿次郎")

    assert_no_difference("Staff.count") do
      assert_equal staff, Staff.upsert_from_roster_row!(employee_number: "９００３", name: "名簿次郎")
    end
  end
end
