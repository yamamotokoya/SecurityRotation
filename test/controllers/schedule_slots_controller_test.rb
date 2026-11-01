require "test_helper"

class ScheduleSlotsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  setup do
    @group = rotation_groups(:one)
    @nine = Time.zone.parse("09:00")
    @ten = Time.zone.parse("10:00")
  end

  def slot(staff, start_time, date: Date.current)
    @group.schedule_slots.create!(staff: staff, post: posts(:one), start_time: start_time,
      end_time: start_time + 1.hour, slot_type: :duty, work_date: date)
  end

  test "同じ日付で同じ時間帯に重複する入れ替えは拒否する" do
    a = slot(staffs(:one), @nine)
    b = slot(staffs(:two), @ten)
    slot(staffs(:one), @ten) # 入れ替えると10時台に staffs(:one) が2つになる

    patch swap_schedule_slot_path(a), params: { target_slot_id: b.id }, as: :json
    assert_response :unprocessable_entity
  end

  test "別の日付の同じ時間帯のコマは重複とみなさない" do
    a = slot(staffs(:one), @nine)
    b = slot(staffs(:two), @ten)
    slot(staffs(:one), @ten, date: Date.current.yesterday) # 昨日の時間割

    patch swap_schedule_slot_path(a), params: { target_slot_id: b.id }, as: :json
    assert_response :success
    assert_equal staffs(:two).id, a.reload.staff_id
  end

  test "別のグループのコマとも、時間帯が同じなら入れ替えられる" do
    a = slot(staffs(:one), @nine)
    b = rotation_groups(:two).schedule_slots.create!(staff: staffs(:two), post: posts(:two), start_time: @nine,
      end_time: @ten, slot_type: :duty, work_date: Date.current)

    patch swap_schedule_slot_path(a), params: { target_slot_id: b.id }, as: :json
    assert_response :success
    assert_equal staffs(:two).id, a.reload.staff_id
    assert_equal staffs(:one).id, b.reload.staff_id
  end

  test "別のグループのコマで、時間帯がずれていれば入れ替えない" do
    a = slot(staffs(:one), @nine)
    b = rotation_groups(:two).schedule_slots.create!(staff: staffs(:two), post: posts(:two), start_time: @nine + 30.minutes,
      end_time: @ten + 30.minutes, slot_type: :duty, work_date: Date.current)

    patch swap_schedule_slot_path(a), params: { target_slot_id: b.id }, as: :json
    assert_response :unprocessable_entity
    assert_equal staffs(:one).id, a.reload.staff_id
  end

  test "別のグループで同じ時間に入っている人とは、二重になる入れ替えをしない" do
    a = slot(staffs(:one), @nine)
    b = rotation_groups(:two).schedule_slots.create!(staff: staffs(:two), post: posts(:two), start_time: @nine,
      end_time: @ten, slot_type: :duty, work_date: Date.current)
    # staffs(:two) は 9 時台にこのグループの別のコマにもいる
    slot(staffs(:two), @nine)

    patch swap_schedule_slot_path(a), params: { target_slot_id: b.id }, as: :json
    assert_response :unprocessable_entity
  end
end
