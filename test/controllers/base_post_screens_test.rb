require "test_helper"

# 基本の配置場所を、画面から読む・コピーする・共有リンクで見るときの決まり(PostActivation の先頭)
class BasePostScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    PostActivation.delete_all
    @gate = Post.create!(name: "基本の正門", rotation_type: "single_post", base_post: true)
    @dock = Post.create!(name: "基本の搬入口", rotation_type: "single_post", base_post: true)
  end

  def activation_queries
    sql = []
    callback = ->(*, payload) { sql << payload[:sql] if payload[:sql].include?("post_activations") }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    sql.size
  end

  test "配置場所の一覧は、まだ決めていない日の基本の配置場所を「必要」と出す" do
    get posts_path
    assert_response :success
    assert_select "tr#post_#{@gate.id} .status-pill-on"
    assert_select "tr#post_#{@dock.id} .status-pill-on"
  end

  test "配置場所の一覧は、配置場所が増えても「必要」の問い合わせが増えない" do
    get posts_path
    few = activation_queries { get posts_path }
    8.times { |n| Post.create!(name: "増やした#{n}", rotation_type: "single_post", base_post: n.even?) }
    PostActivation.where(active_date: Date.current).delete_all
    WorkDay.find_by(date: Date.current)&.update_column(:posts_decided, false)
    get posts_path
    many = activation_queries { get posts_path }
    assert_equal few, many
  end

  test "まだ決めていない日からコピーすると、コピー元の基本の配置場所が入る(コピー元には書き込まない)" do
    source = Date.current + 5
    extra = Post.create!(name: "臨時", rotation_type: "single_post")
    PostActivation.create!(post: extra, active_date: Date.current)

    post copy_from_date_day_templates_path, params: { source_date: source.iso8601 }
    assert_equal [ @gate.id, @dock.id ].sort, PostActivation.where(active_date: Date.current).pluck(:post_id).sort
    assert_not PostActivation.exists?(active_date: source)
  end

  test "共有リンクを開いても、まだ決めていない日の「必要」を書き込まない" do
    day = Date.current + 3
    WorkDay.create!(date: day, share_token: "base-post-share-token")
    sign_out
    get shared_schedule_path("base-post-share-token")
    assert_response :success
    assert_not PostActivation.unscoped.exists?(active_date: day)
    assert_not WorkDay.unscoped.find_by(share_token: "base-post-share-token").posts_decided?
  end
end
