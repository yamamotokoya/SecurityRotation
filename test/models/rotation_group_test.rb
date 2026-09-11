require "test_helper"

class RotationGroupTest < ActiveSupport::TestCase
  test "normalized_sequence_items falls back to post registration order when rotation_sequence is blank" do
    group = RotationGroup.create!(
      name: "検証グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30
    )
    post_a = Post.create!(name: "検証A", required_count: 1, rotation_type: "multi_post")
    post_b = Post.create!(name: "検証B", required_count: 1, rotation_type: "multi_post")
    group.post_ids = [ post_a.id, post_b.id ]

    items = group.normalized_sequence_items

    assert_equal [ { "type" => "post", "post_id" => post_a.id }, { "type" => "post", "post_id" => post_b.id } ], items
  end

  test "normalized_sequence_items keeps a saved custom order including rest markers" do
    group = RotationGroup.create!(
      name: "検証グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30
    )
    post_a = Post.create!(name: "検証A", required_count: 1, rotation_type: "multi_post")
    post_b = Post.create!(name: "検証B", required_count: 1, rotation_type: "multi_post")
    group.post_ids = [ post_a.id, post_b.id ]
    group.sequence_items = [
      { "type" => "post", "post_id" => post_b.id },
      { "type" => "rest" },
      { "type" => "post", "post_id" => post_a.id }
    ]
    group.save!

    items = group.normalized_sequence_items

    assert_equal [
      { "type" => "post", "post_id" => post_b.id },
      { "type" => "rest" },
      { "type" => "post", "post_id" => post_a.id }
    ], items
  end

  test "normalized_sequence_items drops posts that left the group and appends newly joined posts at the end" do
    group = RotationGroup.create!(
      name: "検証グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30
    )
    post_a = Post.create!(name: "検証A", required_count: 1, rotation_type: "multi_post")
    post_b = Post.create!(name: "検証B", required_count: 1, rotation_type: "multi_post")
    post_c = Post.create!(name: "検証C", required_count: 1, rotation_type: "multi_post")

    group.post_ids = [ post_a.id, post_b.id ]
    group.sequence_items = [
      { "type" => "post", "post_id" => post_a.id },
      { "type" => "rest" },
      { "type" => "post", "post_id" => post_b.id }
    ]
    group.save!

    # ポストBが脱退し、代わりにポストCが加入した
    group.post_ids = [ post_a.id, post_c.id ]

    items = group.normalized_sequence_items

    assert_equal [
      { "type" => "post", "post_id" => post_a.id },
      { "type" => "rest" },
      { "type" => "post", "post_id" => post_c.id }
    ], items
  end
end
