require "test_helper"

class PostsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @post = posts(:one)
  end

  test "should get index" do
    get posts_url
    assert_response :success
  end

  test "should get new" do
    get new_post_url
    assert_response :success
  end

  test "should create post" do
    assert_difference("Post.count") do
      post posts_url, params: { post: { min_score: @post.min_score, name: @post.name, notes: @post.notes, required_count: @post.required_count } }
    end

    assert_redirected_to post_url(Post.last)
  end

  test "should show post" do
    get post_url(@post)
    assert_response :success
  end

  test "should get edit" do
    get edit_post_url(@post)
    assert_response :success
  end

  test "should update post" do
    patch post_url(@post), params: { post: { min_score: @post.min_score, name: @post.name, notes: @post.notes, required_count: @post.required_count } }
    assert_redirected_to post_url(@post)
  end

  test "should destroy post" do
    assert_difference("Post.count", -1) do
      delete post_url(@post)
    end

    assert_redirected_to posts_url
  end

  test "new form shows a message when there are no existing cycling groups to join" do
    RotationGroup.where(rotation_type: "multi_post").destroy_all

    get new_post_url
    assert_response :success
    assert_match(/まだ循環グループがありません/, response.body)
  end

  test "new form lists existing cycling groups to join" do
    group = RotationGroup.create!(
      name: "東園エリア",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )

    get new_post_url
    assert_response :success
    assert_select "select#post_rotation_group_code_existing option[value=?]", group.name
  end

  test "edit form pre-selects joining the existing group the post already belongs to" do
    group = RotationGroup.create!(
      name: "東園エリア",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    @post.update!(rotation_type: "multi_post", rotation_group_code: group.name)

    get edit_post_url(@post)
    assert_response :success

    assert_select "input[name=group_choice][value=existing][checked]"
    assert_select "select#post_rotation_group_code_existing option[value=?][selected]", group.name
  end

  test "joining an existing cycling group by name sets the post's rotation fields" do
    group = RotationGroup.create!(
      name: "東園エリア",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )

    patch post_url(@post), params: {
      post: { name: @post.name, required_count: @post.required_count, rotation_type: "multi_post", rotation_group_code: group.name }
    }

    @post.reload
    assert_equal "multi_post", @post.rotation_type
    assert_equal group.name, @post.rotation_group_code
  end
end
