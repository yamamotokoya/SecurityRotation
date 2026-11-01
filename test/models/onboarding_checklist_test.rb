require "test_helper"

class OnboardingChecklistTest < ActiveSupport::TestCase
  setup do
    RotationGroup.destroy_all
    Post.destroy_all
    Staff.destroy_all
    @date = Date.current
  end

  def checklist(date = @date) = OnboardingChecklist.new(date:, work_day: WorkDay.for(date))

  test "空の状態では何も済んでおらず、データを足すと順に済になる" do
    assert_equal 0, checklist.done_count
    assert_equal :posts, checklist.next_item.key

    post = Post.create!(name: "検証門", required_count: 1, rotation_type: "single_post")
    staff = Staff.create!(name: "検証さん", staff_type: "アルバイト")
    assert_equal %i[posts staffs], checklist.items.select(&:done?).map(&:key)

    post.post_activations.create!(active_date: @date)
    staff.work_histories.create!(work_date: @date)
    WorkDay.for(@date).update!(assignments: { post.id.to_s => [ staff.id ] })
    assert_equal :schedule, checklist.next_item.key

    RotationScheduleGenerator.call_grouped_by_code(date: @date)
    WorkDay.for(@date).issue_share_token!
    assert checklist.complete?
  end

  test "3番目以降は日付ごとに判定する" do
    post = Post.create!(name: "日付別門", required_count: 1, rotation_type: "single_post")
    post.post_activations.create!(active_date: @date)

    assert checklist(@date).items.find { |i| i.key == :activations }.done?
    assert_not checklist(@date + 1).items.find { |i| i.key == :activations }.done?
  end

  test "自動配置画面の項目は、同じ画面の STEP 3・STEP 4 へ移動する" do
    anchors = checklist.items.to_h { |i| [ i.key, i.anchor ] }
    assert_equal "step3", anchors[:assignment]
    assert_equal "step4", anchors[:schedule]
    assert_nil anchors[:posts]
  end
end
