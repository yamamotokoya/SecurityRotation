require "test_helper"

class ApplicationHelperTest < ActionView::TestCase
  test "japanese_date_label formats the date with a Japanese weekday" do
    assert_equal "9月1日(火)", japanese_date_label(Date.new(2026, 9, 1))
    assert_equal "12月31日(木)", japanese_date_label(Date.new(2026, 12, 31))
  end
end
