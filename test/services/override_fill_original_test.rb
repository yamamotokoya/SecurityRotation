require "test_helper"

# 例外配置で人が抜けた元の配置場所を、ほかの人で埋めるか空けたままにするか(ScheduleOverride の先頭の fill_original)
class OverrideFillOriginalTest < ActiveSupport::TestCase
  setup do
    @date = Date.current + 200
    Current.work_date = @date
    @nine = Time.zone.parse("09:00")
  end

  def active_post(name, code, required: 1)
    Post.create!(name:, required_count: required, rotation_type: "multi_post", rotation_group_code: code).tap { |p| p.post_activations.create!(active_date: @date) }
  end

  def staff(name, qualification: nil)
    Staff.create!(name:).tap do |s|
      s.work_histories.create!(work_date: @date)
      s.staff_qualifications.create!(qualification:) if qualification
    end
  end

  def run_day!(posts)
    result = StaffAllocator.new(posts:, staffs: Staff.attending_on(@date).to_a, date: @date).call
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
  end

  def at_nine = ScheduleSlot.where(work_date: @date, start_time: @nine).includes(:staff, :post).to_a
  def on_post(post) = at_nine.select { |slot| slot.duty? && slot.post == post }

  # 09:00 に post に入っている人を、例外で休憩にする
  def rest_out!(group, post, fill_original:)
    person = on_post(post).first.staff
    group.schedule_overrides.create!(staff: person, start_time: @nine, work_date: @date, slot_type: :rest, fill_original:)
    RotationScheduleGenerator.new(group, date: @date).call
    person
  end

  def rests = ScheduleSlot.where(work_date: @date).where.not(slot_type: :duty).group(:staff_id).count

  # ---- 班の中だけで回す班 ----
  def setup_rotate
    @a = active_post("入口", "検証班")
    @b = active_post("受付", "検証班")
    3.times { |i| staff("人#{i + 1}") }
    run_day!([ @a, @b ])
    @group = RotationGroup.find_by!(name: "検証班")
  end

  test "班の中だけで回す班: 既定(指定なし)は今までどおり、抜けた配置場所は空く" do
    setup_rotate
    rest_out!(@group, @a, fill_original: nil)
    assert_empty on_post(@a)
  end

  test "班の中だけで回す班: 「埋める」なら、同じコマで休憩中の人を入れる(1日の休憩が多い人から)" do
    setup_rotate
    before = rests
    resting = at_nine.select(&:rest?).map(&:staff)
    person = rest_out!(@group, @a, fill_original: true)

    filler = on_post(@a).sole.staff
    assert_includes resting, filler, "その時間に休憩中だった人が入る"
    assert_not_equal person, filler
    assert_equal before[filler.id] - 1, rests[filler.id], "入った人の休憩は1コマ減り、抜けた人は1コマ増える"
    assert_equal before[person.id] + 1, rests[person.id]
  end

  test "班の中だけで回す班: 「空けたまま」なら空く" do
    setup_rotate
    rest_out!(@group, @a, fill_original: false)
    assert_empty on_post(@a)
  end

  test "「埋める」ときの選び方: 例外の人は動かさず、NGペアの人は入れず、資格者を先に、同じなら1日の休憩が多い人から" do
    license = Qualification.create!(name: "埋める検証の資格")
    a = active_post("資格の入口", "検証班", required: 2)
    a.post_qualification_requirements.create!(qualification: license, required_count: 1)
    partner, plain_many, holder_few, holder_ng, pinned_holder = %w[相方 休憩多い無資格 休憩少ない資格者 NGの資格者 例外の資格者].map do |name|
      staff(name, qualification: (license if name.include?("資格者")))
    end
    group = RotationGroup.create!(name: "検証班", rotation_type: "multi_post")
    group.posts << a
    NgPair.create!(staff: partner, ng_staff: holder_ng, reason: "検証")
    group.set_staffs_on!(@date, [ partner, plain_many, holder_few, holder_ng, pinned_holder ].map(&:id))
    generator = RotationScheduleGenerator.new(group, date: @date)
    seat = { type: :duty, post: a }
    rest = { type: :rest, post: nil }
    roles = { partner => seat, plain_many => rest, holder_few => rest, holder_ng => rest, pinned_holder => rest }
    day_rests = { plain_many.id => 9, holder_few.id => 5, holder_ng.id => 9, pinned_holder.id => 9 }

    generator.send(:fill_vacated!, roles, Set[pinned_holder], [ seat ], day_rests)
    assert_equal seat, roles[holder_few], "資格者を先に(休憩の多い無資格の人より)。NGペアの人・例外の人は選ばない"
    assert_equal 4, day_rests[holder_few.id]

    # 資格の要らない配置場所なら、1日の休憩が多い人から
    b = active_post("受付", "検証班")
    group.posts << b
    generator = RotationScheduleGenerator.new(group, date: @date)
    roles = { partner => { type: :duty, post: b }, plain_many => rest, holder_few => rest }
    generator.send(:fill_vacated!, roles, Set.new, [ { type: :duty, post: b } ], { plain_many.id => 9, holder_few.id => 5 })
    assert_equal :duty, roles[plain_many][:type]
  end

  test "作り直しても「埋める」「空けたまま」は残り、例外を消すと元どおり" do
    setup_rotate
    rest_out!(@group, @a, fill_original: false)
    @group.update!(slot_duration_minutes: 30) # 交代時間の変更などで作り直しても
    RotationScheduleGenerator.new(@group, date: @date).call
    assert_empty on_post(@a)

    @group.overrides_on(@date).update_all(fill_original: true)
    RotationScheduleGenerator.new(@group, date: @date).call
    assert_equal 1, on_post(@a).size

    @group.overrides_on(@date).destroy_all
    RotationScheduleGenerator.new(@group, date: @date).call
    assert_equal 1, on_post(@a).size, "例外を消すとローテーション順どおり"
  end

  # ---- 班をまたいで休憩回しを共有する班 ----
  def setup_shared
    Site.update_all(shared_relief: true)
    @a = Post.create!(name: "単独A", required_count: 1, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: @date) }
    @b = Post.create!(name: "単独B", required_count: 1, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: @date) }
    4.times { |i| staff("共有#{i + 1}") }
    run_day!([ @a, @b ])
    @group = on_post(@a).first.rotation_group
    assert SharedReliefScheduler.shared_on?(@group, @date), "前提: 共有している"
  end

  test "共有の班: 既定と「埋める」は休憩回しの人で埋め、「空けたまま」は空けて、その分ほかの人を休ませる" do
    setup_shared
    regular = SharedReliefScheduler.shared_records(@group.site_id, @date).first["regulars"][@group.id.to_s].first
    person = Staff.find(regular)
    [ nil, true ].each do |fill|
      @group.schedule_overrides.where(staff: person).destroy_all
      @group.schedule_overrides.create!(staff: person, start_time: @nine, work_date: @date, slot_type: :rest, fill_original: fill)
      RotationScheduleGenerator.new(@group, date: @date).call
      assert_equal 1, on_post(@a).size, "fill_original=#{fill.inspect} は埋める"
    end

    @group.overrides_on(@date).update_all(fill_original: false)
    RotationScheduleGenerator.new(@group, date: @date).call
    assert_empty on_post(@a), "空けたまま"
    assert_equal 1, on_post(@b).size, "ほかの席は埋まる"
    assert_equal 3, at_nine.count { |slot| !slot.duty? }, "席が1つ減った分、休む人が増える"
    counts = rests.values
    assert_operator counts.max - counts.min, :<=, 1, "休憩はそろったまま: #{rests}"
  end

  # ---- 「配置場所は固定」の班 ----
  test "「配置場所は固定」の班: 「空けたまま」なら席を空け、人が足りない知らせに数えない" do
    RotationGroup.create!(name: "固定の班", rotation_type: "multi_post", rotation_style: :stay)
    a = active_post("固定の入口", "固定の班")
    b = active_post("固定の受付", "固定の班")
    3.times { |i| staff("固定#{i + 1}") }
    run_day!([ a, b ])
    group = RotationGroup.find_by!(name: "固定の班")
    homes = SharedReliefScheduler.stay_record_for(group, @date)["homes"]
    keeper = Staff.find(homes.key(a.id).to_i)

    group.schedule_overrides.create!(staff: keeper, start_time: @nine, work_date: @date, slot_type: :rest, fill_original: false)
    RotationScheduleGenerator.new(group, date: @date).call
    assert_empty on_post(a)
    assert_empty SharedReliefScheduler.stay_warnings([ group ], @date).grep(/人が足りません/), "要らないと決めた時間は「足りない」と言わない"

    group.overrides_on(@date).update_all(fill_original: nil)
    RotationScheduleGenerator.new(group, date: @date).call
    assert_equal 1, on_post(a).size, "既定は休憩回しの人で埋める"
  end

  test "空けたままのコマは、資格・経験者の知らせで足りないと扱わない" do
    license = Qualification.create!(name: "空ける検証の資格")
    setup_rotate
    @a.post_qualification_requirements.create!(qualification: license, required_count: 1)
    @a.update!(min_a_count: 1)
    rest_out!(@group, @a, fill_original: false)

    texts = QualificationShortageBook.new(@date).entries_for(@group.id).map(&:text) + ExperienceShortageBook.new(@date).entries_for(@group.id).map(&:text)
    assert texts.none? { |text| text.match?(/(\A|、)09:00〜09:30[ 、]/) }, "09:00 のコマは知らせない: #{texts}"
  end

  test "「埋める」ときも、1日でただ1回の休憩は取り上げない(入れる人がいなければ空けたまま)" do
    a = active_post("入口", "検証班")
    out, once, twice = %w[抜ける人 休憩1回 休憩2回].map { |name| staff(name) }
    group = RotationGroup.create!(name: "検証班", rotation_type: "multi_post")
    group.posts << a
    group.set_staffs_on!(@date, [ out, once, twice ].map(&:id))
    generator = RotationScheduleGenerator.new(group, date: @date)
    seat = { type: :duty, post: a }
    rest = { type: :rest, post: nil }

    roles = { out => rest, once => rest, twice => rest }
    generator.send(:fill_vacated!, roles, Set[out], [ seat ], { once.id => 1, twice.id => 2 })
    assert_equal seat, roles[twice], "休憩が2回ある人は入れる"
    assert_equal rest, roles[once]

    roles = { out => rest, once => rest }
    generator.send(:fill_vacated!, roles, Set[out], [ seat ], { once.id => 1 })
    assert_equal rest, roles[once], "ただ1回の休憩の人しかいなければ、入れずに空けたまま"
  end

  test "2人の1日を入れ替えると、例外の「埋める」も相手に写り、相手の元の役割が休憩なら効かない" do
    setup_rotate
    out = on_post(@a).first.staff
    on_b = on_post(@b).first.staff
    resting = at_nine.find(&:rest?).staff
    @group.schedule_overrides.create!(staff: out, start_time: @nine, work_date: @date, slot_type: :rest, fill_original: true)
    RotationScheduleGenerator.new(@group, date: @date).call

    # 受付にいる人と入れ替える: 例外は相手(受付の人)に写り、受付が抜けるので、休憩中の人で埋める
    StaffDaySwap.new(date: @date, staff_a_id: out.id, group_a: @group, staff_b_id: on_b.id, group_b: @group).call
    moved = @group.overrides_on(@date).sole
    assert_equal [ on_b.id, true ], [ moved.staff_id, moved.fill_original ]
    RotationScheduleGenerator.new(@group, date: @date).call
    assert at_nine.find { |slot| slot.staff == on_b }.rest?
    assert_equal 1, on_post(@b).size, "受付は休憩中の人で埋まる"
    assert_equal [ out ], on_post(@a).map(&:staff), "入口には元の人が戻る"

    # 休憩中の人と入れ替える: 例外は休憩中の人に写るが、その時間の元の役割が休憩なので、抜ける配置場所が無く効かない
    StaffDaySwap.new(date: @date, staff_a_id: on_b.id, group_a: @group, staff_b_id: resting.id, group_b: @group).call
    moved = @group.overrides_on(@date).sole
    assert_equal [ resting.id, true ], [ moved.staff_id, moved.fill_original ]
    RotationScheduleGenerator.new(@group, date: @date).call
    assert at_nine.find { |slot| slot.staff == resting }.rest?
    assert_equal [ 1, 1 ], [ on_post(@a).size, on_post(@b).size ], "ローテーション順どおりに入り、だれも余計に入れない"
    assert_equal 1, at_nine.count(&:rest?)
  end
end
