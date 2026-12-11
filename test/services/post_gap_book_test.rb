require "test_helper"

# 時間割で交代ありの配置場所にだれも入っていない時間の知らせ(PostGapBook。新しく使い始めた人の目線の確かめ 2026-12-11)。
# 9:00〜17:00、ローテーション「入口・出口」(入口・出口・休憩所前 12:00〜13:00)・閉場の見回り 16:30〜17:00・救護室(交代なし)に、
# 出勤3人(必要4人)。休憩所前か入口が空くのに、知らせに出ていなかった
class PostGapBookTest < ActiveSupport::TestCase
  setup do
    @date = Date.current + 3
    Current.work_date = @date
    PostActivation.delete_all
    sites(:one).update!(start_time: "09:00", end_time: "17:00", shared_relief: false)
    Current.site = sites(:one).reload
    @entrance = place("入口", "multi_post", code: "入口・出口")
    @exit = place("出口", "multi_post", code: "入口・出口")
    @rest_area = place("休憩所前", "multi_post", code: "入口・出口", from: "12:00", to: "13:00")
    @closing = place("閉場の見回り", "single_post", from: "16:30", to: "17:00")
    @first_aid = place("救護室", "fixed")
  end

  def place(name, type, code: nil, from: nil, to: nil)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: 1, need_start: from.to_s, need_end: to.to_s)
        .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def attend(count)
    (1..count).map { |i| Staff.create!(name: "出勤#{i}").tap { |staff| staff.work_histories.create!(work_date: @date) } }
  end

  def plan! = assert_equal(:created, DailyPlanBuilder.new(date: @date).call.status)

  def covered?(post, minute)
    ScheduleSlot.where(work_date: @date).any? { |slot| slot.duty? && slot.post_id == post.id && slot.start_minute <= minute && minute < slot.end_minute }
  end

  def rotation = RotationGroup.find_by!(name: "入口・出口")

  test "人が足りない日は、ローテーションの配置場所でだれも入っていない時間を、そのローテーションの知らせに出す" do
    attend(3)
    plan!

    book = PostGapBook.new(@date)
    empty = (9 * 60...17 * 60).step(30).flat_map do |minute|
      [ @entrance, @exit, @rest_area ].select { |post| post.needed_at?(minute) && !covered?(post, minute) }.map { |post| [ post, minute ] }
    end
    assert empty.any?, "出勤3人なら、12:00〜13:00 はローテーションの配置場所のどこかが空く"
    empty.each do |post, minute|
      assert book.gaps.any? { |gap| gap.post == post && gap.from <= minute && minute < gap.to }, "#{post.name} の #{ShiftClock.label(minute)} が空きに出ない"
    end

    texts = book.texts_for(rotation.id)
    empty.map(&:first).uniq.each do |post|
      assert texts.any? { |text| text.start_with?("「#{post.name}」の") && text.include?("はだれも入っていません") }, texts.inspect
    end
  end

  test "交代なしの配置と、休憩中の人が入る短い配置場所は、ここでは出さない(別の知らせ)" do
    attend(3)
    plan!

    posts = PostGapBook.new(@date).gaps.map(&:post)
    assert_not_includes posts, @first_aid
    assert_not_includes posts, @closing
  end

  test "人が足りている日は、何も出さない" do
    attend(5)
    plan!

    assert_empty PostGapBook.new(@date).gaps
  end

  test "マスの変更でわざと空けた時間は、空きに数えない" do
    attend(5)
    plan!
    slot = ScheduleSlot.where(work_date: @date, post: @entrance).find { |s| s.start_minute == 10 * 60 }
    rotation.schedule_overrides.create!(staff: slot.staff, work_date: @date, start_time: slot.start_time, slot_type: :rest, vacated_post_id: @entrance.id)
    slot.update!(slot_type: :rest, post: nil)

    assert_empty PostGapBook.new(@date).gaps
  end

  test "2人要る配置場所に1人しかいない時間は、足りない人数を出す" do
    @exit.update!(required_count: 2)
    attend(5)
    plan!
    slot = ScheduleSlot.where(work_date: @date, post: @exit).find { |s| s.start_minute == 10 * 60 }
    slot.update!(slot_type: :rest, post: nil)

    texts = PostGapBook.new(@date).texts_for(rotation.id)
    assert texts.any? { |text| text.include?("「出口」の10:00〜10:30は1人足りません") }, texts.inspect
  end
end
