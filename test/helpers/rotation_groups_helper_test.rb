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

  test "休憩回しの範囲の図: ごとに付けるなら休憩回しは3人(ローテーション2つ・交代ありの配置)、すべてに入るなら1人から5か所へ矢印" do
    own = relief_mode_diagram(:own)
    cross = relief_mode_diagram(:cross)
    assert_equal [ 3, 5 ], rotation_style_diagram_count(own)
    assert_equal [ 1, 5 ], rotation_style_diagram_count(cross)
    [ own, cross ].each do |svg|
      %w[ローテーション1 ローテーション2 交代ありの配置].each { |name| assert_includes svg, ">#{name}</text>" }
    end
  end

  private

  # [休憩回しの人の数, 矢印の数]
  def rotation_style_diagram_count(svg)
    [ svg.scan("rs-person-relief").size, svg.scan("rs-arrow rs-arrow-dashed").size ]
  end
end
