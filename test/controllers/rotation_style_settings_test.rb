require "test_helper"

# 班の回り方(rotation_style)の保存。
# 回り方は画面から選べない(2026-11-21)。送られてきても受け取らない(「配置場所は固定」は 2026-11-26 に計算からも外した)
class RotationStyleSettingsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @date = Date.current
    @posts = %w[検証D 検証E 検証F].map do |name|
      Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "検証固定班", required_count: 1)
        .tap { |post| post.post_activations.create!(active_date: @date) }
    end
    @group = RotationGroup.create!(name: "検証固定班", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    @group.post_ids = @posts.map(&:id)
  end

  test "新しく作るローテーションは「複数の配置場所を回る」。回り方を送っても受け取らない" do
    gate, east = %w[検証新正門 検証新東口].map { |name| Post.create!(name:, rotation_type: "single_post") }
    [ gate, east ].each { |post| RotationGroup.for_post!(post) }

    post rotation_groups_url, params: {
      rotation_group: { name: "検証新班", start_time: "08:00", end_time: "10:00", slot_duration_minutes: 30,
                        rotation_style: "stay", post_ids: [ gate.id, east.id ] }
    }

    assert_redirected_to rotation_groups_url

    assert RotationGroup.find_by!(name: "検証新班").rotate?
  end

  test "時間割の設定で回り方を送っても保存しない(既定は「複数の配置場所を回る」)" do
    assert @group.rotate?

    patch update_settings_rotation_group_url(@group), params: {
      rotation_group: { start_time: "08:00", end_time: "10:00", slot_duration_minutes: 30, rotation_style: "stay" }
    }

    assert_redirected_to rotation_group_url(@group)
    assert @group.reload.rotate?
  end

  test "班の編集で回り方を送っても保存しない" do
    patch rotation_group_url(@group), params: {
      rotation_group: { name: "検証固定班", start_time: "08:00", end_time: "10:00", slot_duration_minutes: 30,
                        rotation_style: "stay", post_ids: @posts.map(&:id) }
    }

    assert @group.reload.rotate?
  end
end
