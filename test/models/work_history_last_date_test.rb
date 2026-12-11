require "test_helper"

# 「前の日」= その日より前で、いちばん近い出勤のあった日(WorkHistory.last_date_before)
class WorkHistoryLastDateTest < ActiveSupport::TestCase
  setup do
    Current.site = sites(:one)
    WorkHistory.unscoped.delete_all
  end

  teardown { Current.reset }

  test "休みの日をはさんでも、いちばん近い出勤のあった日を返す。その日と後の日は見ない" do
    WorkHistory.create!(staff: staffs(:one), work_date: Date.new(2026, 12, 1))
    WorkHistory.create!(staff: staffs(:one), work_date: Date.new(2026, 12, 5))
    WorkHistory.create!(staff: staffs(:two), work_date: Date.new(2026, 12, 10))

    assert_equal Date.new(2026, 12, 5), WorkHistory.last_date_before(Date.new(2026, 12, 10))
    assert_nil WorkHistory.last_date_before(Date.new(2026, 12, 1))
  end

  test "名簿から消した人の出勤の行は数えない" do
    WorkHistory.create!(staff: staffs(:one), work_date: Date.new(2026, 12, 3))
    WorkHistory.create!(staff: nil, staff_name: "辞めた人", work_date: Date.new(2026, 12, 8))

    assert_equal Date.new(2026, 12, 3), WorkHistory.last_date_before(Date.new(2026, 12, 10))
  end
end
