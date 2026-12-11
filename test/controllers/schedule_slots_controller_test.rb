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

  # 新しく使い始めた人の目線の確かめ(2026-12-11): 救護室(交代なし)の人の12:00と、ほかのローテーションの休憩の人の12:00を
  # 入れ替えると、休憩のコマが元のローテーションに残り、共有リンクでその人が2つの表に出ていた。
  # 休憩のコマは、休む人のローテーションに書く(休憩回しの休憩のコマと同じ。SharedReliefScheduler#write_memberships)。
  # 配置場所のコマは、配置場所のローテーションのまま(休憩回しでほかの配置場所に入るコマと同じ)
  test "別のローテーションの休憩のコマと入れ替えると、休憩のコマは休む人のローテーションに移る" do
    ScheduleSlot.delete_all # この日の時間割は、ここで作るコマだけ
    fixed = rotation_groups(:two)
    duty = fixed.schedule_slots.create!(staff: staffs(:one), post: posts(:two), start_time: @nine, end_time: @ten, slot_type: :duty, work_date: Date.current)
    fixed.schedule_slots.create!(staff: staffs(:one), post: posts(:two), start_time: @ten, end_time: @ten + 1.hour, slot_type: :duty, work_date: Date.current)
    rest = @group.schedule_slots.create!(staff: staffs(:two), start_time: @nine, end_time: @ten, slot_type: :rest, work_date: Date.current)
    slot(staffs(:two), @ten)

    patch swap_schedule_slot_path(duty), params: { target_slot_id: rest.id }, as: :json
    assert_response :success

    assert_equal [ staffs(:one).id, fixed.id ], [ rest.reload.staff_id, rest.rotation_group_id ]
    assert_equal [ staffs(:two).id, fixed.id ], [ duty.reload.staff_id, duty.rotation_group_id ]
  end

  test "入れ替えたあとの共有リンクでは、休憩にした人は自分のローテーションの表にだけ出る" do
    ScheduleSlot.delete_all # この日の時間割は、ここで作るコマだけ
    fixed = rotation_groups(:two)
    duty = fixed.schedule_slots.create!(staff: staffs(:one), post: posts(:two), start_time: @nine, end_time: @ten, slot_type: :duty, work_date: Date.current)
    fixed.schedule_slots.create!(staff: staffs(:one), post: posts(:two), start_time: @ten, end_time: @ten + 1.hour, slot_type: :duty, work_date: Date.current)
    rest = @group.schedule_slots.create!(staff: staffs(:two), start_time: @nine, end_time: @ten, slot_type: :rest, work_date: Date.current)
    slot(staffs(:two), @ten)
    staffs(:one).update!(name: "佐藤")
    staffs(:two).update!(name: "渡辺")
    patch swap_schedule_slot_path(duty), params: { target_slot_id: rest.id }, as: :json
    assert_response :success
    post share_link_path
    sign_out

    get shared_schedule_path(WorkDay.find_by!(date: Date.current).share_token)
    assert_response :success
    tables = css_select("section.shared-group").select { |section| section.css("thead th").map(&:text).include?(staffs(:one).name) }
    assert_equal [ fixed.name ], tables.map { |section| section.at_css("h2").text }
  end
end
