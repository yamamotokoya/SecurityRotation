require "test_helper"

class RotationGroupsHelperTest < ActionView::TestCase
  setup do
    @stay = RotationGroup.create!(name: "検証固定班", rotation_type: "multi_post", rotation_style: :stay,
                                  start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    @rotate = RotationGroup.create!(name: "検証回る班", rotation_type: "multi_post",
                                    start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
  end

  test "自動配置画面で見分ける「配置場所は固定」の班の名前は、その班だけ" do
    assert_equal Set.new([ "検証固定班" ]), stay_rotation_group_names([ "検証固定班", "検証回る班" ])
  end

  test "回り方の札と図は出さない(「配置場所は固定」は画面から選べない)" do
    assert_not respond_to?(:rotation_style_pill)
    assert_not respond_to?(:rotation_style_diagram)
  end

  test "班をまたぐ休憩回しの図: 自分の班だけなら休憩回しは班ごとに2人、ほかの班にも入るなら1人から4か所へ矢印" do
    own = rotation_style_diagram_count(relief_mode_diagram(:own))
    cross = rotation_style_diagram_count(relief_mode_diagram(:cross))
    assert_equal [ 2, 4 ], own
    assert_equal [ 1, 4 ], cross
  end

  private

  # [休憩回しの人の数, 矢印の数]
  def rotation_style_diagram_count(svg)
    [ svg.scan("rs-person-relief").size, svg.scan("rs-arrow rs-arrow-dashed").size ]
  end
end
