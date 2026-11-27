require "test_helper"

# 休憩回しを班をまたいで共有して、全員の休憩をそろえる
class SharedReliefSchedulerTest < ActiveSupport::TestCase
  setup do
    # 班をまたぐ共有は現場ごとの設定(初めは使わない)。ここでは使う現場として確かめる
    Site.update_all(shared_relief: true)
    @date = Date.current
    @a = active_post("単独A", "single_post")
    @b = active_post("単独B", "single_post")
    @cycle = %w[循環1 循環2 循環3].map { |name| active_post(name, "multi_post", code: "循環") }
    # 8人・5席(単独A・単独B・循環3カ所)。今までなら単独Aは交代なしになりうる
    @staffs = 8.times.map { |i| Staff.create!(name: "共有#{i + 1}").tap { |s| s.work_histories.create!(work_date: @date) } }
  end

  def active_post(name, type, code: nil, required: 1)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: required)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def slots = ScheduleSlot.where(work_date: @date, staff_id: @staffs.map(&:id))

  def rest_counts = @staffs.to_h { |staff| [ staff.name, slots.where(staff:, slot_type: %w[rest standby]).count ] }

  def generate! = RotationScheduleGenerator.call_grouped_by_code(date: @date)

  # 必要な時間(Post#needed_between?)の外の配置場所の席は数えない
  def assert_every_seat_filled_once
    times = slots.distinct.pluck(:start_time, :end_time)
    assert times.any?
    times.each do |time, finish|
      duty = slots.where(start_time: time, slot_type: :duty)
      needed = [ @a, @b, *@cycle ].map(&:reload).select { |post| post.needed_between?(ShiftClock.minutes(time), ShiftClock.minutes(finish)) }
      assert_equal needed.map(&:id).sort, duty.pluck(:post_id).sort, "#{time.strftime('%H:%M')} の席が全部ちょうど1人で埋まる"
    end
    double = slots.group_by { |slot| [ slot.staff_id, slot.start_time ] }.select { |_, list| list.size > 1 }
    assert_empty double, "同じ人が同じ時間に二重に入らない"
  end

  test "班をまたいで休憩回しをすると、全員の休憩の差がコマ1つ以内になり、休憩0の人がいない" do
    generate!

    counts = rest_counts.values
    assert counts.min.positive?, "休憩0の人がいない: #{rest_counts}"
    assert_operator counts.max - counts.min, :<=, 1, "休憩の差がコマ1つ以内: #{rest_counts}"
    assert_every_seat_filled_once

    record = SharedReliefScheduler.shared_records(@a.site_id, @date).first
    assert_equal 3, record["group_ids"].size
    assert_equal 3, record["reliever_ids"].size
  end

  test "資格が必要な席には資格者が入り、NGペアは同じ持ち場に入らない" do
    license = Qualification.create!(name: "共有検証の資格")
    @cycle.first.post_qualification_requirements.create!(qualification: license, required_count: 1)
    @cycle.first.update!(required_count: 2)
    # 9人・6席にする
    @staffs << Staff.create!(name: "共有9").tap { |s| s.work_histories.create!(work_date: @date) }
    @staffs.first(4).each { |staff| staff.staff_qualifications.create!(qualification: license) }
    NgPair.create!(staff: @staffs[4], ng_staff: @staffs[5], reason: "検証")

    generate!

    slots.where(post: @cycle.first, slot_type: :duty).group_by(&:start_time).each_value do |list|
      assert list.any? { |slot| slot.staff.staff_qualifications.exists?(qualification: license) }, "資格者が入る"
      assert_not (list.map(&:staff_id) & [ @staffs[4].id, @staffs[5].id ]).size == 2, "NGペアが同じ持ち場に入らない"
    end
    counts = rest_counts.values
    assert_operator counts.max - counts.min, :<=, 1, "資格のための入れ替えをしても休憩の差はコマ1つ以内: #{rest_counts}"
  end

  test "配置場所の必要な時間の外は席を作らず、共有した班の1つだけ作り直しても全体が作り直されて二重配置にならない" do
    generate!
    group_a = RotationGroup.find_by!(name: @a.name)
    first = slots.where(post: @a, slot_type: :duty).minimum(:start_time)
    @a.update!(need_start: (first + 1.hour).strftime("%H:%M"), need_end: "23:00")

    RotationScheduleGenerator.new(group_a, date: @date).call

    assert_not slots.where(post: @a, start_time: first, slot_type: :duty).exists?, "必要な時間の前は、単独Aに人を入れない"
    assert slots.where(post: @a, start_time: first + 1.hour, slot_type: :duty).exists?, "必要な時間からは入る"
    assert_every_seat_filled_once
    counts = rest_counts.values
    assert_operator counts.max - counts.min, :<=, 1, "席が減った分の休憩も、みんなでそろう: #{rest_counts}"
  end

  test "巡回順序に休憩の印がある班も共有し、交代間隔の違う班と固定配置は共有せず班の中で回す" do
    generate!
    cycle_group = RotationGroup.find_by!(name: "循環")
    cycle_group.update!(sequence_items: [ *@cycle.map { |post| { "type" => "post", "post_id" => post.id } }, { "type" => "rest" } ])
    group_b = RotationGroup.find_by!(name: @b.name)
    group_b.update!(slot_duration_minutes: 60)
    monitor = active_post("モニター室", "fixed")

    generate!

    record = SharedReliefScheduler.shared_records(@a.site_id, @date).first
    assert_equal [ RotationGroup.find_by!(name: @a.name).id, cycle_group.id ].sort, record["group_ids"].sort,
      "休憩の印がある循環の班は共有し、交代間隔の違う単独Bは外す"
    assert_empty slots.where(post: monitor).where(slot_type: %w[rest standby]).to_a, "固定配置には休憩を入れない"
    assert_equal [ group_b ], SharedReliefScheduler.unshared_groups(RotationGroup.where(name: [ @a.name, @b.name, "循環", "モニター室" ]).to_a, @date)
  end

  test "共有した班の交代間隔を変えると、その班は共有から外れて休憩回しの人が配り直され、時間が重なる二重配置にならない" do
    generate!
    group_b = RotationGroup.find_by!(name: @b.name)
    group_b.update!(slot_duration_minutes: 60)

    RotationScheduleGenerator.new(group_b, date: @date).call

    record = SharedReliefScheduler.shared_records(@a.site_id, @date).first
    assert_not_includes record["group_ids"], group_b.id
    assert_equal 2, record["group_ids"].size
    assert group_b.slots_on(@date).where(post: @b, slot_type: :duty).exists?

    slots.group_by(&:staff_id).each do |staff_id, list|
      list.sort_by(&:start_time).each_cons(2) do |earlier, later|
        assert_operator earlier.end_time, :<=, later.start_time, "スタッフ#{staff_id}の時間が重ならない"
      end
    end
    assert_equal @staffs.size, slots.distinct.count(:staff_id), "全員がどこかの時間割に入っている"
  end

  test "共有を使って作ったあと現場の設定を切ると、1班だけ作り直しても班ごとに戻り、人が抜けず二重配置にならない" do
    generate!
    Site.update_all(shared_relief: false)

    RotationScheduleGenerator.new(RotationGroup.find_by!(name: @a.name), date: @date).call

    assert_empty SharedReliefScheduler.saved(@a.site_id, @date)
    assert_equal @staffs.size, slots.distinct.count(:staff_id), "全員がどこかの班に入っている"
    slots.group_by(&:staff_id).each_value do |list|
      assert_equal 1, list.map(&:rotation_group_id).uniq.size, "1人は1つの班の中だけで回る"
    end
    assert_every_seat_filled_once
  end

  test "現場の設定が初めのまま(使わない)なら共有せず、余った人は班ごとに配る" do
    Site.update_all(shared_relief: false)
    generate!

    assert_empty SharedReliefScheduler.saved(@a.site_id, @date)
    slots.group_by(&:staff_id).each_value { |list| assert_equal 1, list.map(&:rotation_group_id).uniq.size }
  end
end
