require "test_helper"

class RotationGroupsHelperTest < ActionView::TestCase
  setup do
    @stay = RotationGroup.create!(name: "検証固定班", rotation_type: "multi_post", rotation_style: :stay,
                                  start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    @rotate = RotationGroup.create!(name: "検証回る班", rotation_type: "multi_post",
                                    start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
  end

  test "自動配置画面の札は「配置場所は固定」の班の名前だけに付く" do
    assert_equal Set.new([ "検証固定班" ]), stay_rotation_group_names([ "検証固定班", "検証回る班" ])
  end

  test "札は「配置場所は固定」の班だけに出る" do
    assert_dom_equal %(<span class="pill pill-stay" title="持ち場の人は動かず、休憩回しの人が順に入ります">配置場所は固定</span>),
                     rotation_style_pill(@stay)
    assert_nil rotation_style_pill(@rotate)
  end

  test "図は2種類で、読み上げでは飛ばす" do
    %i[rotate stay].each do |style|
      svg = rotation_style_diagram(style)
      assert_includes svg, %(aria-hidden="true")
      assert_equal 3, svg.scan("rs-box").size
    end
    assert_includes rotation_style_diagram(:stay), "rs-person-relief"
    assert_not_includes rotation_style_diagram(:rotate), "rs-person-relief"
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
