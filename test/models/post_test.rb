require "test_helper"

class PostTest < ActiveSupport::TestCase
  test "rotation_group_code is cleared when rotation_type is not multi_post" do
    post = Post.create!(name: "東園巡回", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園エリア")

    post.update!(rotation_type: "single_post")
    assert_nil post.rotation_group_code

    post.update!(rotation_type: "multi_post", rotation_group_code: "東園エリア")
    post.update!(rotation_type: "fixed")
    assert_nil post.rotation_group_code
  end

  test "rotation_group_code is preserved while rotation_type stays multi_post" do
    post = Post.create!(name: "東園巡回", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園エリア")

    post.update!(min_score: 5)

    assert_equal "東園エリア", post.rotation_group_code
  end
end
