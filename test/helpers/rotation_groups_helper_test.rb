require "test_helper"

class RotationGroupsHelperTest < ActionView::TestCase
  test "回り方の札と図は出さない(「配置場所は固定」は画面から選べない)" do
    assert_not respond_to?(:rotation_style_pill)
    assert_not respond_to?(:rotation_style_diagram)
  end

  private

  # [休憩回しの人の数, 矢印の数]
  def rotation_style_diagram_count(svg)
    [ svg.scan("rs-person-relief").size, svg.scan("rs-arrow rs-arrow-dashed").size ]
  end
end
