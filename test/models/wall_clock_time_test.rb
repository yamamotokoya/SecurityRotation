require "test_helper"

class WallClockTimeTest < ActiveSupport::TestCase
  test "the app decides today in Japan time, even before 9:00 when UTC is still the previous day" do
    travel_to Time.utc(2026, 11, 2, 23, 30) do
      assert_equal Date.new(2026, 11, 3), Date.current
    end
  end

  test "a time built in Japan time is saved as the same wall-clock time, not shifted to UTC" do
    group = rotation_groups(:one)
    group.update_columns(start_time: "08:00", end_time: "17:00")
    group.update!(start_time: Time.zone.local(2026, 11, 3, 7, 30))

    raw = ActiveRecord::Base.connection.select_value("SELECT start_time FROM rotation_groups WHERE id = #{group.id}")
    assert_equal "2000-01-01 07:30:00", raw
    assert_equal "07:30", group.reload.start_time.strftime("%H:%M")
  end

  test "looking up slots by a time built in Japan time finds the stored wall-clock time" do
    group = rotation_groups(:one)
    slot = group.schedule_slots.create!(staff: staffs(:one), work_date: Date.current, start_time: "08:00", end_time: "08:30")

    assert_includes ScheduleSlot.where(start_time: Time.zone.local(2026, 11, 3, 8, 0)), slot
  end
end
