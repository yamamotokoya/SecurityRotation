require "test_helper"

# 循環グループに入っている配置場所を、日によって交代ありの配置として使う
class SoloUseTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @a, @b, @c = %w[正門 東口 西口].map { |name| Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "正門エリア") }
    @group = [ @a, @b, @c ].map { |post| RotationGroup.for_post!(post) }.first
    @today = Date.current
    @tomorrow = @today + 1
    @staffs = %w[一 二 三 四 五].map { |name| Staff.create!(name: "単独検証#{name}") }
  end

  def attend_all!(date) = @staffs.each { |staff| staff.work_histories.find_or_create_by!(work_date: date) }

  def double_booked(date)
    ScheduleSlot.where(work_date: date, staff_id: @staffs.map(&:id))
      .group_by { |slot| [ slot.staff_id, slot.start_time ] }.select { |_, slots| slots.size > 1 }
  end

  test "単独で使う日はその配置場所だけで回り、ほかの配置場所はグループで回る。翌日はグループに戻せて、前の日の時間割は残る" do
    PostActivation.set!(@a, @today, solo: true)
    [ @b, @c ].each { |post| PostActivation.set!(post, @today, solo: false) }
    attend_all!(@today)

    RotationScheduleGenerator.call_grouped_by_code(date: @today)

    assert_equal [ @b, @c ].sort, @group.reload.posts.sort
    solo_group = RotationGroup.find_by!(name: @a.name)
    assert solo_group.single_post?
    assert_equal [ @a ], solo_group.posts.to_a
    assert solo_group.slots_on(@today).where(post: @a).exists?
    assert_not @group.slots_on(@today).where(post: @a).exists?
    assert_empty double_booked(@today)

    # 翌日は A もグループで回す
    [ @a, @b, @c ].each { |post| PostActivation.set!(post, @tomorrow, solo: false) }
    attend_all!(@tomorrow)
    RotationScheduleGenerator.call_grouped_by_code(date: @tomorrow)

    assert_equal [ @a, @b, @c ].sort, @group.reload.posts.sort
    assert @group.slots_on(@tomorrow).where(post: @a).exists?
    assert solo_group.reload.slots_on(@today).where(post: @a).exists?, "前の日の単独の時間割は残る"
    assert_empty double_booked(@tomorrow)
  end

  test "グループの欄と交代ありの配置の欄で、その日に必要にできるのはどちらか一方だけ" do
    post toggle_activation_post_url(@a), params: { solo: "1" }
    assert @a.reload.solo_on?(@today)
    assert_match "交代ありの配置で『必要』", flash[:notice]

    post toggle_activation_post_url(@a), params: { solo: "0" }
    assert_equal 1, @a.post_activations.where(active_date: @today).count
    assert_not @a.reload.solo_on?(@today)

    post toggle_activation_post_url(@a), params: { solo: "0" }
    assert_not @a.reload.active_on?(@today)
  end

  test "配置場所一覧では、ローテーションの配置場所が「その日だけ交代ありの配置として使う」の欄にも出て、そう使う日はグループの欄では不要に見える" do
    PostActivation.set!(@a, @today, solo: true)

    get posts_url
    assert_response :success
    assert_select "li#post_#{@a.id}-solo", text: /「正門エリア」に入っています/
    assert_select "li#post_#{@a.id}-solo .day-switch-on"
    assert_select "li#post_#{@a.id} .day-switch-off"
    assert_select "li#post_#{@a.id} .switch-meta", text: /交代ありの配置として使用/
  end

  test "グループ全体を必要にすると、単独で使う指定の配置場所もグループで回すよう揃う" do
    PostActivation.set!(@a, @today, solo: true)

    post toggle_group_activation_posts_url, params: { group_code: "正門エリア" }

    [ @a, @b, @c ].each do |post|
      assert post.reload.active_on?(@today)
      assert_not post.solo_on?(@today)
    end
  end

  test "ひな形と、指定日からのコピーで、単独で使う指定も写る" do
    PostActivation.set!(@a, @today, solo: true)
    PostActivation.set!(@b, @today, solo: false)

    template = DayTemplate.save_from_date!("イベント日", @today)
    template.apply_to!(@tomorrow)
    assert_equal({ @a.id => true, @b.id => false }, PostActivation.entries_on(@tomorrow))

    PostActivation.where(active_date: @tomorrow).delete_all
    patch work_date_url, params: { date: @tomorrow.iso8601 }
    post copy_from_date_day_templates_url, params: { source_date: @today.iso8601 }
    assert_equal({ @a.id => true, @b.id => false }, PostActivation.entries_on(@tomorrow))
  end
end
