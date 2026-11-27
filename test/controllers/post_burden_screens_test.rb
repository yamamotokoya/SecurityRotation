require "test_helper"

# 配置場所の負担度(Post の先頭)。フォームで入れ、配置場所の画面と配置の画面にドクロの印で出す
class PostBurdenScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @post = posts(:one)
  end

  test "フォームで負担度を選んで保存でき、空に戻すと設定なしになる" do
    get edit_post_url(@post)
    assert_select "select[name='post[burden]'] option", text: "設定しない"
    assert_select "select[name='post[burden]'] option[value='2.5']", text: "2.5"
    assert_select ".form-help", text: /スタッフには見えません/

    patch post_url(@post), params: { post: { burden: "2.5" } }
    assert_equal BigDecimal("2.5"), @post.reload.burden
    get edit_post_url(@post)
    assert_select "select[name='post[burden]'] option[selected][value='2.5']"

    patch post_url(@post), params: { post: { burden: "" } }
    assert_nil @post.reload.burden
  end

  test "0.5刻みでない値は日本語のエラーで止める" do
    patch post_url(@post), params: { post: { burden: "4" } }
    assert_response :unprocessable_entity
    assert_select ".alert", text: /負担度は1〜3の0.5刻みで入れてください/
  end

  test "配置場所の一覧と詳細にドクロの印が出て、設定していない配置場所には出ない" do
    @post.update!(burden: 1.5)
    plain = Post.create!(name: "負担度なしの門", rotation_type: "single_post")

    get posts_url
    assert_select "##{ActionView::RecordIdentifier.dom_id(@post)} .burden-skulls[aria-label='負担度 1.5'][title='負担度 1.5']"
    assert_select "##{ActionView::RecordIdentifier.dom_id(plain)} .burden-skulls", count: 0

    get post_url(@post)
    assert_select ".burden-skulls[aria-label='負担度 1.5']"
  end

  test "配置の画面の配置場所のカードにドクロの印が出る" do
    PostActivation.delete_all # ほかの配置場所はこの日は使わない
    heavy = Post.create!(name: "東門", required_count: 1, rotation_type: "single_post", burden: 3)
    plain = Post.create!(name: "西門", required_count: 1, rotation_type: "single_post")
    [ heavy, plain ].each { |post| post.post_activations.create!(active_date: Date.current) }
    2.times { |i| Staff.create!(name: "出勤#{i}").work_histories.create!(work_date: Date.current) }
    post daily_plan_rotation_path, params: { policy: "standard" }

    get rotation_url
    assert_select "#post-card-#{heavy.id} .burden-skulls[aria-label='負担度 3'] svg", count: 3
    assert_select "#post-card-#{plain.id} .burden-skulls", count: 0
  end
end
