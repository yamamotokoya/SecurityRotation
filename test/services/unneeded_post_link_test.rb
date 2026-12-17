require "test_helper"

# その日「不要」にした配置場所は、その日のローテーションの時間割に入らない(分けていない現場。2026-12-17)。
# 本番で起きうる形: ローテーションの配置場所を1つ「不要」にして配置から時間割まで作ったあと、ローテーション順や
# 交代の間隔を変えて1つのローテーションだけ作り直すと、不要の配置場所が時間割に戻っていた
# (一括作成のあとに、不要の配置場所をローテーションにつなぎ直していたため)
class UnneededPostLinkTest < ActiveSupport::TestCase
  setup do
    @day = Date.current + 10
    Current.work_date = @day
    @site = sites(:one).reload
    Current.site = @site
    @gate = Post.create!(name: "不要の試し正門", rotation_type: "multi_post", rotation_group_code: "不要の試しまわり")
    @east = Post.create!(name: "不要の試し東口", rotation_type: "multi_post", rotation_group_code: "不要の試しまわり")
    @west = Post.create!(name: "不要の試し西口", rotation_type: "multi_post", rotation_group_code: "不要の試しまわり")
    PostActivation.replace_on!(@day, { @gate.id => false, @east.id => false })
    4.times { |i| Staff.create!(name: "不要の試し#{i}").tap { |staff| staff.work_histories.create!(work_date: @day) } }
  end

  def group = RotationGroup.find_by!(name: "不要の試しまわり")
  def post_names_in_slots = group.slots_on(@day).where.not(post_id: nil).distinct.pluck(:post_id).map { |id| Post.find(id).name }.sort

  test "不要の配置場所は、配置から時間割まで作ったあと、1つのローテーションだけ作り直しても時間割に入らない" do
    DailyPlanBuilder.new(date: @day).call
    assert_equal [ @gate.name, @east.name ].sort, post_names_in_slots

    RotationScheduleGenerator.new(group.reload, date: @day).call

    assert_equal [ @gate.name, @east.name ].sort, post_names_in_slots
    assert_not_includes group.posts, @west
  end

  test "不要の配置場所を配置場所の画面で編集して保存しても、その日の時間割には入らない" do
    DailyPlanBuilder.new(date: @day).call
    @west.update!(name: "不要の試し西口2")

    PostGroupMembership.sync!(@west, date: @day)

    assert_equal [ @gate.name, @east.name ].sort, post_names_in_slots
  end

  test "不要の配置場所のローテーションも、設定ごと残る(配置場所を必要に戻せば、その日の配置から時間割まで作るときに入る)" do
    DailyPlanBuilder.new(date: @day).call
    assert group.multi_post?

    PostActivation.replace_on!(@day, { @gate.id => false, @east.id => false, @west.id => false })
    DailyPlanBuilder.new(date: @day).call
    assert_equal [ @gate.name, @east.name, @west.name ].sort, post_names_in_slots
  end
  test "分けていない現場では必要な勤務を持てず、その日の配置場所は今までどおり" do
    assert_not @west.set_shifts!([ 1 ])
    assert_empty PostSiteShift.unscoped.where(post_id: @west.id)
    assert_equal [ @gate.id, @east.id ].sort, (Post.active_on(@day).ids & [ @gate.id, @east.id, @west.id ]).sort
  end
end
