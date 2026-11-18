require "test_helper"

# 班の中だけで回す時間割で、資格が要る配置場所には、資格者がいるコマは資格者が入る。
# 資格者が1人でも休憩は回し、その休憩のコマは時間割の画面で知らせる(RotationScheduleGenerator の先頭)
class QualifiedRotationTest < ActiveSupport::TestCase
  setup do
    @date = Date.current + 200
    @license = Qualification.create!(name: "防災センター要員")
  end

  def active_post(name, type, code: nil, required: 1)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: required)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def staff(name, qualified: false)
    Staff.create!(name:).tap do |s|
      s.work_histories.create!(work_date: @date)
      s.staff_qualifications.create!(qualification: @license) if qualified
    end
  end

  def needs_license(post) = post.tap { post.post_qualification_requirements.create!(qualification: @license, required_count: 1) }

  def run_day!(posts)
    result = StaffAllocator.new(posts:, staffs: Staff.attending_on(@date).to_a, date: @date).call
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
  end

  def slots = ScheduleSlot.where(work_date: @date).includes(:staff, :post)
  def qualified?(staff) = staff.staff_qualifications.exists?(qualification: @license)
  def rests = slots.reject(&:duty?).group_by(&:staff).transform_keys(&:name).transform_values(&:size)

  # 資格者がだれか休憩していないのに、資格の要る配置場所に資格の無い人がいるコマ
  def avoidable_gaps(post)
    slots.select { |slot| slot.duty? && slot.post == post && !qualified?(slot.staff) }.select do |slot|
      slots.any? { |other| other.start_time == slot.start_time && other.duty? && other.post != post && qualified?(other.staff) }
    end
  end

  # 同じ人数・同じ配置場所で、資格の決まりが無いときの休憩の差(ローテーション順どおりでも、コマ数が人数で
  # 割り切れなければ差が出る)。資格者の入れ替えで、これより差を広げない
  def rest_gap_without_license(post)
    reqs = post.post_qualification_requirements.map { |req| [ req.qualification_id, req.required_count ] }
    post.post_qualification_requirements.destroy_all
    ScheduleSlot.where(work_date: @date).delete_all
    run_day!(Post.active_on(@date).to_a)
    gap = rests.values.max - rests.values.min
    reqs.each { |qid, count| post.post_qualification_requirements.create!(qualification_id: qid, required_count: count) }
    ScheduleSlot.where(work_date: @date).delete_all
    gap
  end

  def times_without_holder(post) = slots.select { |slot| slot.duty? && slot.post == post && !qualified?(slot.staff) }.map(&:start_label)

  test "単独交代を資格者1人と資格の無い人で回すと、資格者の休憩は回し、休憩の間だけ資格の無い人が入る" do
    gate = needs_license(active_post("防災センター", "single_post"))
    staff("資格者", qualified: true)
    staff("無資格")
    run_day!([ gate ])

    assert_equal({ "資格者" => 9, "無資格" => 9 }, rests, "資格者の休憩を取り上げない")
    resting_times = slots.select { |slot| slot.staff.name == "資格者" && !slot.duty? }.map(&:start_label)
    assert_equal resting_times, times_without_holder(gate), "資格の無い人が入るのは、資格者が休憩中のコマだけ"
  end

  test "班2か所を3人(資格者1人)で回すと、資格者は休憩以外のコマは資格の要る配置場所に入り、休憩は回す" do
    gate = needs_license(active_post("防災センター", "multi_post", code: "検証班"))
    lot = active_post("駐車場", "multi_post", code: "検証班")
    staff("資格者", qualified: true)
    staff("無資格1")
    staff("無資格2")
    baseline = rest_gap_without_license(gate)
    run_day!([ gate, lot ])

    assert_empty avoidable_gaps(gate), "資格者が駐車場にいて、防災センターに資格の無い人がいるコマは無い"
    assert_equal 6, rests["資格者"], "資格者も3コマに1回休む: #{rests}"
    assert_operator rests.values.max - rests.values.min, :<=, baseline, "休憩の差は資格の決まりが無いときと同じまで: #{rests}"
    resting_times = slots.select { |slot| slot.staff.name == "資格者" && !slot.duty? }.map(&:start_label)
    assert_equal resting_times.sort, times_without_holder(gate).sort
  end

  test "2か所を4人(資格者1人)で回しても、資格者がいるコマは資格者が入り、休憩は偏らない" do
    gate = needs_license(active_post("防災センター", "multi_post", code: "検証班"))
    lot = active_post("駐車場", "multi_post", code: "検証班")
    staff("資格者", qualified: true)
    3.times { |i| staff("無資格#{i + 1}") }
    baseline = rest_gap_without_license(gate)
    run_day!([ gate, lot ])

    assert_empty avoidable_gaps(gate)
    assert_operator rests.values.max - rests.values.min, :<=, baseline, "休憩の差は資格の決まりが無いときと同じまで: #{rests}"
    assert_operator rests["資格者"], :>=, 8, "資格者も半分近く休む: #{rests}"
    resting_times = slots.select { |slot| slot.staff.name == "資格者" && !slot.duty? }.map(&:start_label)
    assert_equal resting_times.sort, times_without_holder(gate).sort, "資格の無い人が入るのは、資格者の休憩中だけ"
  end

  test "資格者が2人いれば、交代で休んでも資格の要る配置場所はいつも資格者になる" do
    gate = needs_license(active_post("防災センター", "multi_post", code: "検証班"))
    lot = active_post("駐車場", "multi_post", code: "検証班")
    staff("資格者1", qualified: true)
    staff("資格者2", qualified: true)
    staff("無資格1")
    staff("無資格2")
    baseline = rest_gap_without_license(gate)
    run_day!([ gate, lot ])

    assert_empty times_without_holder(gate), "休憩: #{rests}"
    assert_operator rests.values.max - rests.values.min, :<=, baseline, "休憩の差は資格の決まりが無いときと同じまで: #{rests}"
  end

  test "例外配置で決めたコマは、資格の入れ替えでも動かさない" do
    gate = needs_license(active_post("防災センター", "single_post"))
    holder = staff("資格者", qualified: true)
    plain = staff("無資格")
    run_day!([ gate ])
    group = slots.first.rotation_group
    duty_at = slots.find { |slot| slot.staff == holder && slot.duty? }

    # 資格者が防災センターにいるコマを、例外で休憩にし、資格の無い人を例外で防災センターに入れる
    group.schedule_overrides.create!(staff: holder, start_time: duty_at.start_time, work_date: @date, slot_type: :rest)
    group.schedule_overrides.create!(staff: plain, start_time: duty_at.start_time, work_date: @date, slot_type: :duty, post: gate)
    RotationScheduleGenerator.new(group, date: @date).call

    at = slots.select { |slot| slot.start_time == duty_at.start_time }.to_h { |slot| [ slot.staff.name, [ slot.slot_type, slot.post&.name ] ] }
    assert_equal({ "資格者" => [ "rest", nil ], "無資格" => [ "duty", "防災センター" ] }, at)
  end

  test "資格者を入れ替えても、NGペアが同じ配置場所に入るコマは増やさない" do
    gate = active_post("防災センター", "multi_post", code: "検証班", required: 2)
    active_post("駐車場", "multi_post", code: "検証班")
    holder = staff("資格者", qualified: true)
    3.times { |i| NgPair.create!(staff: holder, ng_staff: staff("無資格#{i + 1}"), reason: "検証") }
    ng_times = lambda do
      ScheduleSlot.where(work_date: @date).delete_all
      run_day!(Post.active_on(@date).to_a)
      slots.select { |slot| slot.duty? && slot.post == gate }.group_by(&:start_time).count { |_, list| list.size > 1 && list.map(&:staff).include?(holder) }
    end

    without = ng_times.()
    needs_license(gate)
    assert_operator ng_times.(), :<=, without, "入れ替えで NGペアの組を増やさない"
  end
  test "余った人を班に回すとき、資格が要る配置場所の班へは資格者を先に回す(班ごとの人数は変えない)" do
    gate = needs_license(active_post("防災センター", "single_post"))
    lot = active_post("駐車場", "single_post")
    seat_holder = staff("ゲートの資格者", qualified: true)
    lot_staff = staff("駐車場の人")
    spare_plain = staff("余りの無資格")
    spare_holder = staff("余りの資格者", qualified: true)
    cluster_data = RotationScheduleGenerator.build_cluster_data([ gate, lot ], [ seat_holder, lot_staff, spare_plain, spare_holder ],
                                                                { gate.id.to_s => [ seat_holder.id ], lot.id.to_s => [ lot_staff.id ] }, date: @date)
    staffs_of = ->(post) { cluster_data.values.find { |data| data[:posts].include?(post) }[:staffs] }

    assert_includes staffs_of.(gate), spare_holder, "資格者が1人の防災センターの班へ、余りの資格者を回す"
    assert_includes staffs_of.(lot), spare_plain
    assert_equal [ 2, 2 ], [ staffs_of.(gate).size, staffs_of.(lot).size ]
  end
  test "班をまたいで休憩回しを共有する現場でも、資格者が1人なら休憩は回し、そのコマを「休憩中のため」と知らせる" do
    Site.update_all(shared_relief: true)
    gate = needs_license(active_post("防災センター", "single_post"))
    lot = active_post("駐車場", "single_post")
    staff("資格者", qualified: true)
    3.times { |i| staff("無資格#{i + 1}") }
    run_day!([ gate, lot ])
    group = slots.find { |slot| slot.post == gate }.rotation_group
    assert SharedReliefScheduler.shared_on?(group, @date), "前提: 共有している"

    assert_operator rests["資格者"], :>=, 8, "資格者も休む(前は1日休めなかった): #{rests}"
    assert_operator rests.values.max - rests.values.min, :<=, 1, "共有の休憩のそろえ方はそのまま: #{rests}"
    resting_times = slots.select { |slot| slot.staff.name == "資格者" && !slot.duty? }.map(&:start_label)
    assert_equal resting_times.sort, times_without_holder(gate).sort, "資格の無い人が入るのは、資格者の休憩中だけ"

    view = ActionView::Base.empty.extend(RotationGroupsHelper)
    assert_equal 1, view.qualification_shortages_for(group, @date).size
    assert_match(/\A.+ は資格者（資格者さん）が休憩中のため、「防災センター」（必要な資格: 防災センター要員）に資格者がいません\z/,
                 view.qualification_shortages_for(group, @date).first)
  end
end
