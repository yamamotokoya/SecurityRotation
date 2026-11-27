require "test_helper"

# 配置場所の画面を「その日の配置場所(スイッチ)」と「登録・編集」に分けた画面の決まり(ROADMAP 2-14)
class DayPostsScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    PostActivation.delete_all
    @today = Date.current
    @gate = Post.create!(name: "検証正門", rotation_type: "multi_post", rotation_group_code: "検証正面", base_post: true)
    @desk = Post.create!(name: "検証受付", rotation_type: "multi_post", rotation_group_code: "検証正面", base_post: true)
    RotationGroup.for_post!(@gate)
    @dock = Post.create!(name: "検証搬入口", rotation_type: "single_post")
    @aid = Post.create!(name: "検証例外", rotation_type: "single_post", exception_only: true)
  end

  test "配置場所の画面は、その日の必要な数と、ローテーションごと・1カ所ずつのスイッチを出す" do
    get posts_path
    assert_response :success
    needed = Post.active_on(@today).count
    assert_select ".day-posts-total strong", text: needed.to_s
    assert_select "a.help-mark[href=?]", help_path(anchor: "help-base-posts")

    assert_select "section.switch-card[aria-label=?]", "ローテーション「検証正面」" do
      assert_select ".switch-row-head button.day-switch-on[role=switch][aria-checked=true]"
      assert_select ".switch-row-head input[name=group_code][value=?]", "検証正面"
      assert_select "li#post_#{@gate.id} .badge-base", text: "基本"
    end
    assert_select "li#post_#{@dock.id} button.day-switch-off[aria-checked=false]"
    # 前に例外専用だった配置場所も、ふつうの配置場所としてスイッチを出す(例外専用は 2026-11-26 に外した)
    assert_select "li#post_#{@aid.id} button.day-switch-off[aria-checked=false]"
    # 登録・編集は別の画面。オレンジのボタンはこの画面に置かない
    assert_select "a[href=?]", manage_posts_path, text: /配置場所の登録・編集/
    assert_select "a[href=?]", new_post_path, 0
    assert_select ".btn-primary", 0
    # ひな形・ほかの日からコピーは外した(基本の配置場所で足りるため)
    assert_no_match "ひな形", response.body
  end

  test "ローテーションの一部だけ必要な日は、見出しのスイッチが「一部」になり、押すと全部必要になる" do
    get posts_path
    post toggle_activation_post_path(@desk), params: { solo: "0" }
    get posts_path
    assert_select ".switch-row-head button.day-switch-mixed[aria-checked=mixed]", text: /一部/
    assert_select "li#post_#{@desk.id} button.day-switch-off"

    post toggle_group_activation_posts_path, params: { group_code: "検証正面" }
    assert @desk.reload.active_on?(@today)
  end

  test "配置場所が多くても、ページを分けずに1ページに全部出す" do
    25.times { |n| Post.create!(name: "検証追加#{n}", rotation_type: "single_post") }
    get posts_path
    assert_select ".switch-card-single li.switch-row", Post.where.not(rotation_type: "multi_post").count
    assert_select ".posts-pagination", 0
  end

  test "登録・編集の画面は、配置場所の一覧と［配置場所を登録］［資格］を出し、各行から編集へ行ける" do
    get manage_posts_path
    assert_response :success
    assert_select ".btn-primary", 1
    assert_select "a.btn-primary[href=?]", new_post_path, text: /配置場所を登録/
    assert_select "a[href=?]", qualifications_path, text: "資格"
    assert_select "#post_#{@gate.id}" do
      assert_select ".badge-base", text: "基本"
      assert_select ".manage-group", text: /「検証正面」/
      assert_select "a[href=?]", edit_post_path(@gate, return_to: manage_posts_path), text: "編集"
    end
    assert_select "#post_#{@dock.id} .manage-group", text: /なし（交代ありの配置）/
    assert_select "#post_#{@aid.id} .manage-group", text: /なし（交代ありの配置）/
    # その日の「必要」は見ないので、まだ決めていない日の基本の配置場所を書き込まない
    assert_not PostActivation.exists?(active_date: @today)
  end

  test "登録・更新・削除のあとは、登録・編集の画面に戻る" do
    post posts_path, params: { post: { name: "検証新規", required_count: 1, rotation_type: "single_post" } }
    assert_redirected_to manage_posts_path
    patch post_path(@dock), params: { post: { name: "検証搬入口2" } }
    assert_redirected_to manage_posts_path
  end

  test "配置の画面の上に、その日の配置場所の数と［編集］を出し、開くと同じスイッチが並ぶ" do
    get rotation_path
    assert_response :success
    count = Post.active_on(@today).count
    assert_select "details#day-posts:not([open])" do
      assert_select "summary .day-posts-bar-count", text: "#{count}カ所"
      assert_select "summary .when-closed", text: "編集"
      assert_select "section.switch-card[aria-label=?]", "ローテーション「検証正面」"
      # 切り替えたら、開いたまま配置の画面へ戻る
      assert_select "li#post_#{@dock.id} input[name=return_to][value=?]", rotation_path(edit_posts: 1)
    end

    post toggle_activation_post_path(@dock), params: { solo: "0", return_to: rotation_path(edit_posts: 1) }
    assert_redirected_to rotation_path(edit_posts: 1)
    assert @dock.reload.active_on?(@today)
    follow_redirect!
    assert_select "details#day-posts[open]"
    assert_select "summary .day-posts-bar-count", text: "#{count + 1}カ所"
  end

  test "切り替えの戻り先に外のサイトを渡しても、押した画面へ戻す" do
    post toggle_activation_post_path(@dock), params: { solo: "0", return_to: "https://evil.example.com/" },
                                             headers: { "HTTP_REFERER" => posts_url }
    assert_redirected_to posts_url
  end
  test "ローテーションのカードの見出しに［ローテーションを編集］があり、編集のあとこの画面へ戻る(済んだ日も出す)" do
    group = RotationGroup.multi_post.find_by!(name: "検証正面")
    edit_link = edit_rotation_group_path(group, return_to: posts_path)

    get posts_path
    assert_select "section.switch-card[aria-label=?] .switch-row-head a.btn-outline[href=?]",
                  "ローテーション「検証正面」", edit_link, text: "ローテーションを編集"
    # ローテーションに入っていない配置場所のカードには出さない
    assert_select "section.switch-card-single a", text: "ローテーションを編集", count: 0
    assert_select ".btn-primary", 0

    # 済んだ日も出す(編集の画面は設定の保存だけになり、その日の時間割は作り直さない)
    patch work_date_path, params: { date: (@today - 2).iso8601 }
    get posts_path
    assert_select "a[href=?]", edit_link, text: "ローテーションを編集"
  end
end
