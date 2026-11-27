require "test_helper"

# 基本のローテーション(RotationGroup#base_rotation。PostActivation の先頭。ROADMAP 2-14 の1)。
# まだ決めていない日は、基本のローテーションに入っている配置場所を、基本の配置場所でなくても「必要」にする。
# 決めた日・済んだ日・見るだけの画面では入れない(基本の配置場所と同じ決まり)
class BaseRotationTest < ActiveSupport::TestCase
  setup do
    @day = Date.current + 10
    @front = RotationGroup.create!(name: "正面・受付", rotation_type: "multi_post", base_rotation: true)
    @gate = Post.create!(name: "正面", rotation_type: "multi_post", rotation_group_code: "正面・受付")
    @desk = Post.create!(name: "受付", rotation_type: "multi_post", rotation_group_code: "正面・受付")
    @back = RotationGroup.create!(name: "裏口・搬入", rotation_type: "multi_post")
    @rear = Post.create!(name: "裏口", rotation_type: "multi_post", rotation_group_code: "裏口・搬入")
    @dock = Post.create!(name: "搬入", rotation_type: "multi_post", rotation_group_code: "裏口・搬入")
    @event = Post.create!(name: "イベント広場", rotation_type: "single_post")
  end

  test "今あるローテーション・新しく作るローテーションは、基本のローテーションにしない(既定は印なし)" do
    assert_not RotationGroup.create!(name: "通用口・駐車場", rotation_type: "multi_post").base_rotation?
  end

  test "交代ありの配置の専用のもの(single_post)には印を付けない(配置場所の基本の印で足りる)" do
    solo = RotationGroup.create!(name: "イベント広場", rotation_type: "single_post", base_rotation: true)
    assert_not solo.base_rotation?
  end

  test "まだ決めていない日は、基本のローテーションの配置場所が、基本の配置場所でなくても「必要」になる" do
    assert_not @gate.base_post?
    assert_equal [ @gate, @desk ].map(&:id).sort, Post.active_on(@day).ids.sort
    assert_equal({ @gate.id => false, @desk.id => false }, PostActivation.entries_on(@day), "ローテーションで回す(単独で使う印は無し)")
    assert_not @rear.active_on?(@day), "基本でないローテーションは入れない"
    assert_not @event.active_on?(@day)
  end

  test "基本の配置場所と一緒に入る。両方に当たる配置場所も1回だけ" do
    @gate.update!(base_post: true)
    @event.update!(base_post: true)
    assert_equal [ @gate, @desk, @event ].map(&:id).sort, Post.active_on(@day).ids.sort
  end

  test "基本の配置場所が1つも無くても、基本のローテーションがあれば入れて、決めた日にする" do
    assert_not Post.base_posts.exists?
    Post.active_on(@day).load
    assert PostActivation.decided_on?(@day)
  end

  test "手動で外した日は、基本のローテーションの配置場所でも戻らない(全部外しても「必要 0」のまま)" do
    Post.active_on(@day).load
    PostActivation.find_by!(post: @desk, active_date: @day).destroy
    assert_equal [ @gate.id ], Post.active_on(@day).ids
    PostActivation.where(active_date: @day).destroy_all
    assert_empty Post.active_on(@day).ids
  end

  test "決めた日(ひな形・ほかの日からのコピー)には入れない" do
    PostActivation.replace_on!(@day, { @event.id => false })
    assert_equal [ @event.id ], Post.active_on(@day).ids
  end

  test "済んだ日(日本時間の今日より前の日)には書かない。今日には入る" do
    [ Date.current - 1, Date.current - 30 ].each do |past|
      assert_empty Post.active_on(past).ids
      assert_not PostActivation.unscoped.exists?(active_date: past)
      assert_nil WorkDay.find_by(date: past)
    end
    assert_equal [ @gate, @desk ].map(&:id).sort, Post.active_on(Date.current).ids.sort
  end

  test "見るだけの読み方(共有リンクの並べ替え)では入れない" do
    assert_empty Post.activated_on(@day).ids
    assert_not PostActivation.exists?(active_date: @day)
  end

  test "あとで基本のローテーションにしても、決めた日の「必要」は変えない。まだ決めていない次の日には入る" do
    Post.active_on(@day).load
    @back.update!(base_rotation: true)
    Current.checked_post_days = nil
    assert_not @rear.active_on?(@day)
    assert @rear.active_on?(@day + 1)
  end

  test "基本のローテーションから外した配置場所・印を外したローテーションは、まだ決めていない日には入らない。決めた日はそのまま" do
    Post.active_on(@day).load
    @desk.update!(rotation_type: "single_post")
    Current.checked_post_days = nil
    assert @desk.active_on?(@day), "決めた日の「必要」はそのまま"
    assert_equal [ @gate.id ], Post.active_on(@day + 1).ids

    @front.update!(base_rotation: false)
    Current.checked_post_days = nil
    assert_empty Post.active_on(@day + 2).ids
    assert_equal [ @gate, @desk ].map(&:id).sort, Post.active_on(@day).ids.sort
  end

  test "前に例外専用だった配置場所は、基本のローテーションに入っていても毎日の「必要」に入れない" do
    @desk.update_column(:exception_only, true)
    assert_equal [ @gate.id ], Post.active_on(@day).ids
  end

  test "ほかの現場の基本のローテーションは入らない" do
    Current.set(site: sites(:two)) do
      RotationGroup.create!(name: "正面・受付", rotation_type: "multi_post", base_rotation: true)
      @other = Post.create!(name: "別現場の正面", rotation_type: "multi_post", rotation_group_code: "正面・受付")
    end
    @front.update!(base_rotation: false)
    assert_empty Post.active_on(@day).ids
    assert_not PostActivation.unscoped.exists?(post: @other, active_date: @day)
  end

  test "まだ決めていない日の「必要」の一覧(書き込まない)にも、基本のローテーションの配置場所が入る" do
    assert_equal({ @desk.id => false, @gate.id => false }.sort.to_h, PostActivation.entries_with_base_on(@day).sort.to_h)
    assert_not PostActivation.exists?(active_date: @day)
  end
end
