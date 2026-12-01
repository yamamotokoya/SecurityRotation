require "test_helper"

# 時間割のマスの変更(休憩にする・必要な時間の配置場所に回す。ScheduleOverride の先頭。2026-11-26 作り手の決め)。
# 変えたマスは作り直しても残り、抜けた配置場所は空けたまま。［配置から時間割まで作る］では持ち越さない
class SlotChangeTest < ActiveSupport::TestCase
  setup do
    @date = Date.current
    Current.work_date = @date
    @staffs = []
    Site.update_all(shared_relief: false)
    sites(:one).reload
  end

  def active_post(name, type: "multi_post", code: nil, **attrs)
    Post.create!(name:, required_count: 1, rotation_type: type, rotation_group_code: code, **attrs)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def staff(name)
    Staff.create!(name:).tap do |s|
      s.work_histories.create!(work_date: @date)
      @staffs << s
    end
  end

  def group(name, type: "multi_post", from: "08:00", to: "12:00")
    RotationGroup.create!(name:, rotation_type: type, start_time: Time.zone.parse(from), end_time: Time.zone.parse(to), slot_duration_minutes: 60)
  end

  def slots = ScheduleSlot.where(work_date: @date, staff_id: @staffs.map(&:id)).includes(:post).to_a
  def at(minute, person) = slots.find { |slot| slot.start_minute == minute && slot.staff_id == person.id }
  def duty_at(minute, post) = slots.select { |slot| slot.start_minute == minute && slot.duty? && slot.post_id == post.id }

  def change!(person, minute, to)
    slot = at(minute, person)
    ScheduleOverride.where(work_date: @date, staff_id: person.id).select { |c| c.start_minute == minute }.each(&:destroy!)
    attrs = to == :rest ? { slot_type: :rest } : { slot_type: :duty, post: to }
    slot.rotation_group.schedule_overrides.create!(attrs.merge(staff: person, work_date: @date, start_time: slot.start_time, next_day: slot.next_day,
                                                               vacated_post_id: (slot.post_id if slot.duty?)))
    assert RotationScheduleGenerator.new(slot.rotation_group, date: @date).call
  end

  def assert_no_double_booking
    double = slots.group_by { |slot| [ slot.staff_id, slot.start_minute ] }.select { |_, list| list.size > 1 }
    assert_empty double, "同じ人が同じ時間に二重に入らない"
  end

  # 入口・受付の2カ所を3人で回すローテーション(班の中だけで回す)
  def setup_rotate
    group("正面")
    @a = active_post("入口", code: "正面")
    @b = active_post("受付", code: "正面")
    @people = %w[佐藤 鈴木 高橋].map { |name| staff(name) }
    RotationScheduleGenerator.call_grouped_by_code(date: @date)
    @group = RotationGroup.find_by!(name: "正面")
  end

  test "休憩にしたマスは休憩になり、抜けた配置場所はだれも入れずに空け、空けた配置場所を記録する" do
    setup_rotate
    worker = @people.find { |person| at(9 * 60, person).duty? }
    post = at(9 * 60, worker).post
    change!(worker, 9 * 60, :rest)

    assert at(9 * 60, worker).rest?
    assert_empty duty_at(9 * 60, post), "抜けた配置場所は空けたまま"
    assert_equal post.id, ScheduleOverride.find_by!(staff: worker).vacated_post_id
    assert_no_double_booking
  end

  test "変えたマスは、交代時間を変えて作り直しても・［この配置で時間割を作る］でも残り、［配置から時間割まで作る］では持ち越さない" do
    setup_rotate
    worker = @people.find { |person| at(10 * 60, person).duty? }
    change!(worker, 10 * 60, :rest)

    @group.update!(end_time: Time.zone.parse("13:00"))
    assert RotationScheduleGenerator.new(@group, date: @date).call
    assert at(10 * 60, worker).rest?, "設定を変えて作り直しても残る"

    RotationScheduleGenerator.call_grouped_by_code(date: @date)
    assert at(10 * 60, worker).rest?, "一括で作り直しても(この配置で時間割を作る)残る"

    RotationScheduleGenerator.call_grouped_by_code(date: @date, clear_changes: true)
    assert_empty ScheduleOverride.where(work_date: @date), "配置からやり直すときは持ち越さない"
  end

  test "人を足して来た時刻から組み直しても、変えたマスは残る" do
    setup_rotate
    worker = @people.find { |person| at(11 * 60, person).duty? }
    change!(worker, 11 * 60, :rest)

    newcomer = staff("朝の追加")
    @group.add_staff_on!(@date, newcomer, arrival_minute: 10 * 60)
    assert RotationScheduleGenerator.new(@group, date: @date, from_minute: 10 * 60).call
    assert at(11 * 60, worker).rest?
    assert at(10 * 60, newcomer), "足した人も入る"
    assert_no_double_booking
  end

  test "必要な時間の配置場所へ回すと、その配置場所に入り、元の配置場所は空く" do
    setup_rotate
    group("閉館の見回り", type: "single_post")
    patrol = active_post("閉館の見回り", type: "single_post", need_start: "11:00", need_end: "12:00")
    staff("見回りの人")
    RotationScheduleGenerator.call_grouped_by_code(date: @date)
    worker = @people.find { |person| at(11 * 60, person).duty? && at(11 * 60, person).post_id != patrol.id }
    post = at(11 * 60, worker).post
    change!(worker, 11 * 60, patrol)

    assert_equal patrol.id, at(11 * 60, worker).post_id
    # どこにも組み込まない必要な時間の配置場所には専用の人は付かず(OpenPostFiller。2026-12-01)、回した人で埋まるので、
    # 休憩中の人をもう1人入れない
    assert_equal [ worker.id ], duty_at(11 * 60, patrol).map(&:staff_id), "回した人だけ"
    assert_empty duty_at(11 * 60, post), "元の配置場所は空けたまま"
    assert_no_double_booking
  end

  test "休憩回しを共有する現場でも、休憩にした人の持ち場はほかの人で埋めず、作り直しても残る" do
    Site.update_all(shared_relief: true)
    sites(:one).reload
    group("正面")
    group("搬入口", type: "single_post")
    %w[入口 受付].each { |name| active_post(name, code: "正面") }
    dock = active_post("搬入口", type: "single_post")
    5.times { |i| staff("共有#{i + 1}") }
    RotationScheduleGenerator.call_grouped_by_code(date: @date)
    assert SharedReliefScheduler.shared_on?(RotationGroup.find_by!(name: "正面"), @date), "前提: 共有している"

    worker = @staffs.find { |person| at(9 * 60, person)&.duty? && at(9 * 60, person).post_id == dock.id }
    change!(worker, 9 * 60, :rest)
    assert at(9 * 60, worker).rest?
    assert_empty duty_at(9 * 60, dock), "休憩にした人の持ち場は空けたまま"
    assert_equal dock.id, ScheduleOverride.find_by!(staff: worker).vacated_post_id

    assert RotationScheduleGenerator.new(RotationGroup.find_by!(name: "正面"), date: @date).call
    assert at(9 * 60, worker).rest?, "まとまりのほかの班から作り直しても残る"
    assert_no_double_booking
  end

  test "休憩回しを共有する現場で、休憩回しの人を休憩にしても、入っていた配置場所はその持ち場の人でも埋めない" do
    Site.update_all(shared_relief: true)
    sites(:one).reload
    group("正面")
    group("搬入口", type: "single_post")
    %w[入口 受付].each { |name| active_post(name, code: "正面") }
    active_post("搬入口", type: "single_post")
    5.times { |i| staff("共有#{i + 1}") }
    RotationScheduleGenerator.call_grouped_by_code(date: @date)
    relievers = SharedReliefScheduler.shared_reliever_ids(sites(:one).id, @date)
    slot = slots.find { |s| s.duty? && relievers.include?(s.staff_id) && s.start_minute > 8 * 60 }
    assert slot, "前提: 休憩回しの人が持ち場の人の休憩に入っているコマがある"
    minute, post, worker = slot.start_minute, slot.post, slot.staff
    change!(worker, minute, :rest)

    assert at(minute, worker).rest?
    assert_empty duty_at(minute, post), "入っていた配置場所は空けたまま(持ち場の人も入れない)"
    assert_no_double_booking
  end

  test "交代なしの配置の人も、そのコマだけ休憩にできる" do
    group("救護室", type: "fixed")
    aid = active_post("救護室", type: "fixed")
    nurse = staff("救護の人")
    RotationScheduleGenerator.call_grouped_by_code(date: @date)
    change!(nurse, 10 * 60, :rest)

    assert at(10 * 60, nurse).rest?
    assert_empty duty_at(10 * 60, aid)
    assert at(11 * 60, nurse).duty?
  end
end
