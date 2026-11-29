require "test_helper"

# あとで基本にしたとき(PostActivation の先頭)。もう「必要」を決めた日のうち今日以降の日にも、
# 基本にした配置場所を「必要」で足す。今日より前の日は変えない。まだ決めていない日は、読むときに入る(2026-11-28)
class BaseAddedLaterTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @today = Date.current
    @gate = Post.create!(name: "正面ゲート", rotation_type: "single_post")
    @desk = Post.create!(name: "受付", rotation_type: "single_post")
    @back = Post.create!(name: "搬入口", rotation_type: "single_post")
    PostActivation.where(active_date: (@today - 1)..(@today + 1)).delete_all
    # 今日と昨日は、もう決めた日(正面ゲートだけ必要)
    [ @today - 1, @today ].each { |d| PostActivation.unscoped.create!(post: @gate, active_date: d) }
  end

  def needed_on(date) = PostActivation.unscoped.where(active_date: date, post_id: [ @gate.id, @desk.id, @back.id ]).pluck(:post_id).sort

  test "配置場所を基本にすると、今日(もう決めた日)にも必要で入り、昨日は変わらない" do
    patch post_url(@desk), params: { post: { base_post: "1" } }
    assert_equal [ @gate.id, @desk.id ].sort, needed_on(@today)
    assert_equal [ @gate.id ], needed_on(@today - 1)

    get posts_url
    assert_response :success

    # 基本を外しても、今日の必要からは外さない
    patch post_url(@desk), params: { post: { base_post: "0" } }
    assert_equal [ @gate.id, @desk.id ].sort, needed_on(@today)
  end

  test "ローテーションを基本にすると、入っている配置場所が今日(もう決めた日)にも必要で入る" do
    group = RotationGroup.create!(name: "受付・搬入口", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    [ @desk, @back ].each { |p| p.update!(rotation_type: "multi_post", rotation_group_code: group.name) }
    assert_equal [ @gate.id ], needed_on(@today)

    patch rotation_group_url(group), params: { rotation_group: { name: group.name, start_time: "08:00", end_time: "17:00",
                                                                 slot_duration_minutes: 30, base_rotation: "1",
                                                                 post_ids: [ @desk.id, @back.id ] } }
    assert group.reload.base_rotation?
    assert_equal [ @gate.id, @desk.id, @back.id ].sort, needed_on(@today)
    assert_equal [ @gate.id ], needed_on(@today - 1)
  end

  test "前から基本の配置場所の交代のしかたを変えただけなら、手動で不要にした日に戻さない" do
    @desk.update!(base_post: true) # 今日は決めた日で、受付は不要のまま(手動で外した扱い)
    patch post_url(@desk), params: { post: { rotation_type: "fixed" } }
    assert_equal "fixed", @desk.reload.rotation_type
    assert_equal [ @gate.id ], needed_on(@today)
  end
end
