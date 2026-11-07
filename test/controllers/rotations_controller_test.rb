require "test_helper"

class RotationsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  # ★ 修正: scaffold が生成したまま(rotations_show_url / rotations_create_url
  # という存在しないヘルパーを使っていた)だったため、実際のルート
  # (root と単数リソース rotation の show / create)に合わせて書き直す。
  test "root shows the rotation screen" do
    get root_url
    assert_response :success
  end

  test "should get show" do
    get rotation_url
    assert_response :success
  end

  test "create runs auto assignment and redirects back to the rotation screen" do
    post rotation_url, params: { policy: "target_just" }
    assert_redirected_to rotation_path
    assert_match(/目標の点ぴったり/, flash[:notice])
  end

  test "a post switched from multi_post to single_post shows up as standalone, not still under its old circulating group" do
    staff = Staff.create!(name: "検証太郎", employee_number: "disp-1")
    staff.work_histories.create!(work_date: Date.current)

    post = Post.create!(name: "東園巡回", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園エリア")

    # ポスト編集画面と同じ経路(PostsController#update)で単独交代へ変更する
    patch post_url(post), params: { post: { name: post.name, required_count: post.required_count, rotation_type: "single_post", rotation_group_code: "" } }
    assert post.reload.rotation_group_code.nil?
    post.post_activations.create!(active_date: Date.current)

    post rotation_path, params: { policy: "target_just" }
    get rotation_path
    assert_response :success

    assert_select ".cluster-title", text: "東園エリア", count: 0
    assert_select "[data-post-card='#{post.id}'] .pill", text: "単独"
  end

  test "自動配置の理由を保存し、手動で動かした人は「手動で変更」になる" do
    target = Post.create!(name: "理由検証ポスト", required_count: 1, rotation_type: "single_post")
    target.post_activations.create!(active_date: Date.current)
    staff = Staff.create!(name: "理由検証さん", staff_type: "アルバイト")
    staff.work_histories.create!(work_date: Date.current)

    post rotation_path, params: { policy: "reserve_veteran" }
    work_day = WorkDay.find_by!(date: Date.current)
    holder = work_day.assignments[target.id.to_s].first
    assert work_day.assignment_notes.dig(target.id.to_s, "reasons", holder.to_s).present?

    patch rotation_path, params: { staff_id: holder, from_id: target.id.to_s, to_id: "unassigned" }, as: :json
    patch rotation_path, params: { staff_id: holder, from_id: "unassigned", to_id: target.id.to_s }, as: :json
    assert_equal [ "手動で変更" ], work_day.reload.assignment_notes.dig(target.id.to_s, "reasons", holder.to_s)

    get rotation_path
    assert_response :success
    assert_match "手動で変更", response.body
  end
end
