require "test_helper"

# 基本の配置場所(Post#base_post。PostActivation の先頭)。
# その日の「必要」をまだ決めていない日は基本の配置場所を「必要」にし、手動で決めた日は、その内容を守る
class BasePostTest < ActiveSupport::TestCase
  setup do
    @day = Date.current + 10
    @gate = Post.create!(name: "正面ゲート", rotation_type: "single_post", base_post: true)
    @parking = Post.create!(name: "駐車場", rotation_type: "single_post", base_post: true)
    @event = Post.create!(name: "イベント広場", rotation_type: "single_post")
  end

  test "今ある配置場所・新しく作る配置場所は、基本の配置場所にしない(既定は印なし)" do
    assert_not posts(:one).base_post?
    assert_not Post.create!(name: "通用口", rotation_type: "single_post").base_post?
  end

  test "まだ決めていない日は、基本の配置場所が「必要」になる。単独で使う印は付けない" do
    assert_equal [ @gate, @parking ].map(&:id).sort, Post.active_on(@day).ids.sort
    assert_equal({ @gate.id => false, @parking.id => false }, PostActivation.entries_on(@day))
    assert @gate.active_on?(@day)
    assert_not @event.active_on?(@day)
  end

  test "一度入れたあとに基本の配置場所を足しても、その日の「必要」は変えない" do
    Post.active_on(@day).load
    @event.update!(base_post: true)
    assert_not @event.active_on?(@day)
    assert @event.active_on?(@day + 1), "まだ決めていない次の日には入る"
  end

  test "手動で外した配置場所は、基本の配置場所でも戻らない" do
    Post.active_on(@day).load
    PostActivation.find_by!(post: @gate, active_date: @day).destroy
    assert_equal [ @parking.id ], Post.active_on(@day).ids
  end

  test "全部外した日は「必要 0」のまま。基本の配置場所が勝手に戻らない" do
    Post.active_on(@day).load
    PostActivation.where(active_date: @day).destroy_all
    assert_empty Post.active_on(@day).ids
    assert PostActivation.decided_on?(@day)
  end

  test "まだ決めていない日に1つ「必要」にしたら、基本の配置場所も一緒に入る(一覧に出ていた分)" do
    PostActivation.set!(@event, @day)
    assert_equal [ @gate, @parking, @event ].map(&:id).sort, Post.active_on(@day).ids.sort
  end

  test "ひな形を当てはめた日は、ひな形の内容を守る(基本の配置場所を足さない)" do
    template = DayTemplate.create!(name: "イベント日", post_ids: [ @event.id ])
    template.apply_to!(@day)
    assert_equal [ @event.id ], Post.active_on(@day).ids
  end

  test "空のひな形・必要の無い日からコピーした日も、決めた日として「必要 0」のまま" do
    PostActivation.replace_on!(@day, {})
    assert_empty Post.active_on(@day).ids
  end

  test "ほかの日からコピーした日は、その内容を守る" do
    PostActivation.set!(@event, @day - 1)
    PostActivation.where(post: [ @gate, @parking ], active_date: @day - 1).destroy_all
    PostActivation.replace_on!(@day, PostActivation.entries_on(@day - 1))
    assert_equal [ @event.id ], Post.active_on(@day).ids
  end

  test "配置場所の絞り込みを付けて読んでも、基本の配置場所は全部入る" do
    assert_equal [ @gate.id ], Post.where(id: @gate.id).active_on(@day).ids
    assert @parking.active_on?(@day)
  end

  test "例外専用の配置場所は、印が付いていても入れない" do
    spare = Post.create!(name: "臨時", rotation_type: "single_post", exception_only: true, base_post: true)
    assert_not spare.active_on?(@day)
  end

  test "ほかの現場の基本の配置場所は入らない。ほかの現場の日は、その現場で開くまで決めない" do
    other = Current.set(site: sites(:two)) { Post.create!(name: "別現場の門", rotation_type: "single_post", base_post: true) }
    Post.active_on(@day).load
    assert_not PostActivation.unscoped.exists?(post: other, active_date: @day)
    assert_not WorkDay.unscoped.find_by(site: sites(:two), date: @day)&.posts_decided?

    Current.set(site: sites(:two)) { assert_equal [ other.id ], Post.active_on(@day).ids }
  end

  test "配置場所を消したときは、手動で外したことにしない(その日の作業データを作らない)" do
    @event.post_activations.create!(active_date: @day)
    @event.destroy!
    assert_nil WorkDay.find_by(date: @day)
  end
  test "日本時間の今日より前の日には書かない。開いただけで過去の日の「必要」は増えない" do
    past = Date.current - 30
    assert_empty Post.active_on(past).ids
    assert_not @gate.active_on?(past)
    assert_not PostActivation.unscoped.exists?(active_date: past)
    assert_nil WorkDay.find_by(date: past)
  end

  test "夜勤の最中に前の日を開いても、前の日に決めてあった「必要」はそのまま読める" do
    yesterday = Date.current - 1
    PostActivation.create!(post: @event, active_date: yesterday)
    assert_equal [ @event.id ], Post.active_on(yesterday).ids, "基本の配置場所は足さない"
    assert_equal [ @gate.id, @parking.id ].sort, Post.active_on(Date.current).ids.sort, "今日は埋まる"
  end

  test "1つの画面の中では、決めたかの確かめは現場・日付ごとに1回だけ" do
    Post.active_on(@day).load
    assert_queries_count(0) { 3.times { PostActivation.fill_base_posts_on!(@day) } }
  end

  test "決めたかの確かめは、呼んだ側の絞り込み(例外専用を除く)を引き継がない" do
    spare = Post.create!(name: "臨時", rotation_type: "single_post", exception_only: true)
    PostActivation.create!(post: spare, active_date: @day)
    assert_empty Post.for_rotation.active_on(@day).ids, "例外専用だけ必要にした日も、決めた日"
  end

  test "確かめてから書くまでに、ほかの画面が決めていたら書かない" do
    answers = [ false, true ]
    PostActivation.stub(:decided_on?, ->(_date) { answers.shift }) do
      PostActivation.fill_base_posts_on!(@day)
    end
    assert_not PostActivation.exists?(active_date: @day)
  end

  test "その日の作業データを、ほかの画面が同時に作っていても(一意の検証に当たっても)決めた印を付けられる" do
    made = WorkDay.create!(date: @day)
    racing = Object.new
    def racing.find_or_create_by!(*) = raise(ActiveRecord::RecordInvalid)
    original = WorkDay.method(:unscoped)
    calls = 0
    WorkDay.stub(:unscoped, ->(*args) { (calls += 1) == 1 ? racing : original.call(*args) }) do
      WorkDay.mark_posts_decided!(@day)
    end
    assert_equal 2, calls, "作れなかったので読み直した"
    assert made.reload.posts_decided?
  end

  test "まだ決めていない日の「必要」の一覧は、基本の配置場所になる(その日には書き込まない)" do
    assert_equal({ @gate.id => false, @parking.id => false }, PostActivation.entries_with_base_on(@day))
    assert_not PostActivation.exists?(active_date: @day)
    PostActivation.replace_on!(@day, {})
    assert_equal({}, PostActivation.entries_with_base_on(@day))
  end

  test "サンプルデータの配置場所は、基本の配置場所にしない(あとで足した自分の配置場所と混ざらない)" do
    SampleData.load!(Date.current, force: true)
    assert Post.where(sample: true).exists?
    assert_not Post.where(sample: true).base_posts.exists?
  end
end
