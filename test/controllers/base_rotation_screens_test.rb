require "test_helper"

# 基本のローテーション(RotationGroup#base_rotation。ROADMAP 2-14 の1)の画面。
# ローテーションの編集のチェック・説明、本日の配置場所・ローテーションの一覧・配置場所の登録・編集の「基本」の札、
# 共有リンクでは入れないこと
class BaseRotationScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    PostActivation.delete_all
    @today = Date.current
    @gate = Post.create!(name: "検証正門", rotation_type: "single_post")
    @desk = Post.create!(name: "検証受付", rotation_type: "single_post")
  end

  def make_rotation!(base:)
    post rotation_groups_url, params: { rotation_group: { name: "検証正面", start_time: "08:00", end_time: "12:00", slot_duration_minutes: 30,
                                                          base_rotation: base ? "1" : "0", post_ids: [ @gate.id, @desk.id ] } }
    assert_redirected_to rotation_groups_url
    RotationGroup.multi_post.find_by!(name: "検証正面")
  end

  test "新しく作るときは「基本のローテーションに設定する」が外れていて、説明とくわしい説明へのリンクがある" do
    get new_rotation_group_url
    assert_select "input[type=checkbox][name=?]:not([checked])", "rotation_group[base_rotation]"
    assert_select "#rotation-group-base-help", text: /毎日使うローテーションです。ローテーションに入っている配置場所が、自動でその日の「必要な配置場所」に設定されます/
    assert_select "#rotation-group-base-help a[href=?]", help_path(anchor: "help-base-posts")
    assert_select ".btn-primary", 1
  end

  test "チェックを付けて作ると保存され、基本の配置場所でなくても、まだ決めていない日に「必要」になる" do
    group = make_rotation!(base: true)
    assert group.base_rotation?
    assert_not @gate.reload.base_post?

    get posts_url
    assert_select ".day-posts-total strong", text: "2"
    assert_select "section.switch-card[aria-label=?] .switch-row-head .badge-base", "ローテーション「検証正面」", text: "基本"
    assert_select "li#post_#{@gate.id} .badge-base", 0, "配置場所そのものは基本の配置場所ではない"
  end

  test "札は、ローテーションの一覧・配置場所の登録・編集にも出る。外すと消える" do
    group = make_rotation!(base: true)

    get rotation_groups_url
    assert_select "td.cell-main .badge-base", text: "基本"
    get manage_posts_url
    assert_select "#post_#{@gate.id} .manage-group .badge-base", text: "基本"
    get edit_rotation_group_url(group)
    assert_select "input[type=checkbox][name=?][checked]", "rotation_group[base_rotation]"

    patch rotation_group_url(group), params: { rotation_group: { base_rotation: "0", post_ids: [ @gate.id, @desk.id ] } }
    assert_not group.reload.base_rotation?
    get rotation_groups_url
    assert_select ".badge-base", 0
    get manage_posts_url
    assert_select ".manage-group .badge-base", 0
    get posts_url
    assert_select ".switch-row-head .badge-base", 0
  end

  test "チェックを外したまま作ったローテーションは、まだ決めていない日にも「必要」にしない" do
    make_rotation!(base: false)
    get posts_url
    assert_select ".day-posts-total strong", text: "0"
  end

  test "交代ありの配置の編集(時刻と交代の間隔だけ)には、チェックを出さない" do
    solo = RotationGroup.create!(name: "検証正門", rotation_type: "single_post")
    get edit_rotation_group_url(solo)
    assert_select "input[name=?]", "rotation_group[base_rotation]", 0
  end

  test "基本のローテーションから外した配置場所・消したローテーションは、決めた日の「必要」を変えない" do
    group = make_rotation!(base: true)
    get posts_url
    assert PostActivation.exists?(post: @desk, active_date: @today)

    east = Post.create!(name: "検証東口", rotation_type: "single_post")
    patch rotation_group_url(group), params: { rotation_group: { post_ids: [ @gate.id, east.id ] } }
    assert_not @desk.reload.in_cycle?
    assert PostActivation.exists?(post: @desk, active_date: @today), "外した日(今日)の「必要」はそのまま"
    assert PostActivation.exists?(post: east, active_date: @today), "基本のローテーションに入れた配置場所は、決めた日(今日)にも入る(2026-11-28)"
    delete rotation_group_url(group)
    assert_equal [ @gate, @desk, east ].map(&:id).sort, PostActivation.where(active_date: @today).pluck(:post_id).sort

    patch work_date_path, params: { date: (@today + 1).iso8601 }
    get posts_url
    assert_not PostActivation.exists?(active_date: @today + 1), "まだ決めていない次の日には入らない"
  end

  test "共有リンクの画面では、まだ決めていない日でも「必要」を入れない" do
    make_rotation!(base: true)
    day = @today + 3
    WorkDay.create!(date: day, share_token: "base-rotation-share-token-0001")
    sign_out

    get shared_schedule_path("base-rotation-share-token-0001")
    assert_response :success
    assert_not PostActivation.unscoped.exists?(active_date: day)
    assert_not WorkDay.unscoped.find_by!(share_token: "base-rotation-share-token-0001").posts_decided?
  end

  test "使い方のページの「基本の配置場所」の節に、基本のローテーションの説明がある" do
    get help_url
    assert_select "section[aria-labelledby=help-base-posts]", text: /基本のローテーションに設定する/
  end
end
