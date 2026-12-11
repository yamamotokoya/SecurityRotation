require "test_helper"

# 特定の時間だけ要る配置場所(Post の先頭の「必要な時間」。作り手の決め 2026-12-01)。
# (A) ローテーションに組み込めば、そのローテーションの人が交代で受け持つ(必要な時間の外は、ほかの配置場所・休憩に回る)
# (B) どこにも組み込まなければ、その時間に休憩中の人が入る(専用の人は取らない。OpenPostFiller)
# 休憩回しは「ローテーションごと」(Site#shared_relief = false)の現場で確かめる(実際の現場は、ローテーションどうしが離れている)
class TimedPostsTest < ActiveSupport::TestCase
  setup do
    @date = Date.current + 3
    Current.work_date = @date
    sites(:one).update!(start_time: "08:30", end_time: "17:00", shared_relief: false)
    Current.site = sites(:one).reload
  end

  def rotation(name, from, to)
    RotationGroup.create!(name:, rotation_type: "multi_post", start_time: Time.zone.parse(from), end_time: Time.zone.parse(to), slot_duration_minutes: 30)
  end

  def place(name, code: nil, from: nil, to: nil, type: code ? "multi_post" : "single_post")
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: 1, need_start: from.to_s, need_end: to.to_s)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def attend(count)
    @staffs = (1..count).map { |i| Staff.create!(name: "出勤#{i}").tap { |s| s.work_histories.create!(work_date: @date) } }
  end

  def plan! = DailyPlanBuilder.new(date: @date).call

  def slots = ScheduleSlot.where(work_date: @date).includes(:post, :rotation_group).to_a

  # 作り手の形(仮の時刻): 現場 8:30〜17:00。ローテA 8:30〜17:00 に配置1〈8:30〜16:00〉・配置2、
  # ローテB 9:30〜17:00 に配置3〈9:30〜16:00〉・配置4。特定の時間の配置場所7つ。出勤8名
  TRIAL = [ [ "開門正門", "08:30", "09:30", "A" ], [ "開門東門", "08:30", "09:30", "A" ], [ "搬入", "10:00", "11:00", "A" ],
            [ "昼窓口", "11:00", "13:00", "A" ], [ "昼案内", "12:00", "13:00", "B" ], [ "閉門見回", "16:00", "17:00", "A" ],
            [ "閉門西", "16:00", "17:00", "B" ] ].freeze

  def build_trial(inside:)
    rotation("A", "08:30", "17:00")
    rotation("B", "09:30", "17:00")
    @rotation_posts = [ place("配置1", code: "A", from: "08:30", to: "16:00"), place("配置2", code: "A"),
                        place("配置3", code: "B", from: "09:30", to: "16:00"), place("配置4", code: "B") ]
    @timed_posts = TRIAL.map { |name, from, to, code| place(name, code: (code if inside), from:, to:) }
    attend(8)
  end

  # 作り手の実際の現場の形: ローテ「池門」9:00〜17:00(池門入口〈9:00〜16:00〉・池門出口)、
  # ローテ「弁天」8:30〜17:00(弁天入口〈8:30〜16:00〉・弁天出口)。特定の時間の配置場所7つ。出勤8名。
  # inside: true なら、アイアイ(池門側)は池門に、アイアイ(弁天側)は弁天に組み込む(ほかの5つはどこにも組み込まない)
  REAL = [ [ "小獣館開館", "10:00", "10:30", nil ], [ "小獣館閉館", "16:30", "16:45", nil ], [ "ビバリウム閉館", "16:00", "16:30", nil ],
           [ "アイアイ(池門側)", "16:30", "16:45", "池門" ], [ "アイアイ(弁天側)", "16:30", "16:45", "弁天" ],
           [ "観覧通路入口", "16:00", "16:30", nil ], [ "観覧通路出口", "16:00", "16:30", nil ] ].freeze

  def build_real(inside:)
    rotation("池門", "09:00", "17:00")
    rotation("弁天", "08:30", "17:00")
    @rotation_posts = [ place("池門入口", code: "池門", from: "09:00", to: "16:00"), place("池門出口", code: "池門"),
                        place("弁天入口", code: "弁天", from: "08:30", to: "16:00"), place("弁天出口", code: "弁天") ]
    @timed_posts = REAL.map { |name, from, to, code| place(name, code: (code if inside), from:, to:) }
    attend(8)
  end

  # ローテーションの配置場所は、そのローテーションの勤務時間のうち必要な時間に、どのコマも空かない
  def assert_rotation_posts_covered(all = slots)
    (@rotation_posts + @timed_posts.select(&:in_cycle?)).each do |post|
      group = RotationGroup.find_by!(name: post.rotation_group_code)
      RotationScheduleGenerator.new(group, date: @date).time_slots.each do |from, to|
        from, to = ShiftClock.slot_minute(from), ShiftClock.slot_minute(to)
        next unless post.needed_between?(from, to)

        assert all.any? { |slot| slot.duty? && slot.post_id == post.id && slot.start_minute <= from && slot.end_minute >= to },
               "#{post.name} の #{ShiftClock.label(from)} が空いている"
      end
    end
  end

  # どこにも組み込まない配置場所は、必要な時間のあいだ、だれかが入っている
  def assert_open_posts_covered
    assert_empty OpenPostFiller.gaps(@date).map { |post, from, to| "#{post.name} #{ShiftClock.label(from)}〜#{ShiftClock.label(to)}" }
  end

  def assert_no_double_booking(all = slots)
    all.group_by(&:staff_id).each do |staff_id, list|
      list.combination(2).each do |a, b|
        assert_not a.start_minute < b.end_minute && b.start_minute < a.end_minute,
                   "#{Staff.find(staff_id).name} が #{a.start_label} に二重に入っている"
      end
    end
  end

  def assert_everyone_rests(all = slots)
    @staffs.each do |staff|
      assert all.any? { |slot| slot.staff_id == staff.id && slot.rest? }, "#{staff.name} にも休憩が回る"
    end
  end

  def assert_whole_shape(result)
    assert_equal :created, result.status
    assert_nil result.shortage, "「足りない」と出ない"
    all = slots
    assert_rotation_posts_covered(all)
    assert_open_posts_covered
    assert_no_double_booking(all)
    assert_everyone_rests(all)
  end

  test "(A) 仮の時刻: ローテーションに組み込むと、配置1〜4も特定の時間の配置場所も空かず、全員に休憩が回り、足りないと出ない" do
    build_trial(inside: true)
    assert_whole_shape(plan!)
    # 名札は通常の配置(配置1・配置2)だけ。特定時間の配置には付けず、その分の人はローテAの休憩回しに入る
    # (ローテAに入る人数は、同時に要る4人〈8:30〜9:30 の4か所〉のまま)
    assignments = WorkDay.for(@date).assignments
    assert_equal [ 1, 1 ], %w[配置1 配置2].map { |name| assignments[Post.find_by!(name:).id.to_s].size }
    assert_equal 0, %w[開門正門 開門東門 搬入 昼窓口 閉門見回].sum { |name| assignments[Post.find_by!(name:).id.to_s].size }
    assert_operator RotationGroup.find_by!(name: "A").staffs_on(@date).count, :>=, 4
    assert_empty SharedReliefScheduler.shared_records(sites(:one).id, @date), "休憩回しを共有したことにはしない"
  end

  test "(B) 仮の時刻: どこにも組み込まないと、専用の人を取らず、その時間に休憩中の人が入る" do
    build_trial(inside: false)
    result = plan!
    assert_whole_shape(result)
    assignments = WorkDay.for(@date).assignments
    assert(@timed_posts.all? { |post| assignments[post.id.to_s].empty? }, "自動配置で専用の人を取らない")
    # 特定の時間の配置場所に入ったのは、どれもローテーションのメンバー(その時刻に勤務時間内の人)
    members = RotationGroup.where(name: %w[A B]).flat_map { |group| group.staffs_on(@date).ids }
    assert(slots.select { |slot| @timed_posts.map(&:id).include?(slot.post_id) }.all? { |slot| members.include?(slot.staff_id) })
  end

  test "(A) 実際の現場: アイアイを池門・弁天に組み込み、ほかの5つはどこにも組み込まない" do
    build_real(inside: true)
    assert_whole_shape(plan!)
  end

  test "(B) 実際の現場: 7つともどこにも組み込まない" do
    build_real(inside: false)
    assert_whole_shape(plan!)
  end

  test "15分だけの必要な時間(16:30〜16:45)は、重なる 16:30 のコマに1人ずつ入り、空き・二重にならない" do
    build_real(inside: false)
    plan!
    at = slots.select { |slot| slot.start_minute == 16 * 60 + 30 && slot.duty? }
    %w[小獣館閉館 アイアイ(池門側) アイアイ(弁天側) 池門出口 弁天出口].each do |name|
      assert_equal 1, at.count { |slot| slot.post.name == name }, "16:30 の #{name} は1人"
    end
    assert_equal at.size, at.map(&:staff_id).uniq.size
  end

  test "ローテーションの時間割を1つだけ作り直しても、特定の時間の配置場所に入れ直し、二重にならない" do
    build_trial(inside: false)
    plan!
    RotationScheduleGenerator.new(RotationGroup.find_by!(name: "B"), date: @date).call
    all = slots
    assert_no_double_booking(all)
    assert_open_posts_covered
    assert_rotation_posts_covered(all)
  end

  test "休憩中の人がいない時間は空けて、空いている時間として知らせる" do
    rotation("A", "08:30", "17:00")
    @rotation_posts = [ place("配置1", code: "A"), place("配置2", code: "A") ]
    @timed_posts = [ place("昼窓口", from: "12:00", to: "13:00") ]
    attend(2)
    plan!
    gaps = OpenPostFiller.gaps(@date)
    assert_equal [ [ "昼窓口", 12 * 60, 13 * 60 ] ], gaps.map { |post, from, to| [ post.name, from, to ] }
    assert_no_double_booking
  end

  test "人数を時間で数える: 同時に要る人数・延べの人数。一日中の配置場所だけなら必要人数の合計と同じ" do
    all_day = [ Post.new(required_count: 2), Post.new(required_count: 1) ]
    assert_equal 3, Post.peak_need(all_day)
    assert_equal 3.0, Post.average_need(all_day, 8 * 60, 17 * 60)

    timed = all_day + [ Post.new(required_count: 1, need_start_minute: 16 * 60, need_end_minute: 17 * 60) ]
    assert_equal 4, Post.peak_need(timed)
    assert_in_delta 3 + 1 / 9.0, Post.average_need(timed, 8 * 60, 17 * 60), 0.001
    assert_equal({ required: 4, attending: 3, short: 1 }, DailyPlanBuilder.staff_shortage(timed, 3))
    assert_nil DailyPlanBuilder.staff_shortage(timed, 4)
  end

  test "一日中の配置場所だけの現場は、自動配置・見込み・足りない人数が今までどおり" do
    rotation("A", "08:30", "17:00")
    posts = [ place("配置1", code: "A"), place("配置2", code: "A"), place("駐車場") ]
    attend(5)
    result = StaffAllocator.new(posts:, staffs: @staffs, date: @date).call
    assert_equal [ 1, 1, 1 ], posts.map { |post| result.assignments[post.id.to_s].size }
    forecast = RestForecast.new(posts, @staffs, result.assignments, date: @date)
    unit = forecast.for_post(posts.first)
    assert_equal unit.seats, unit.need
    assert_equal({ required: 3, attending: 2, short: 1 }, DailyPlanBuilder.staff_shortage(posts, 2))
  end

  # ---- レビューの指摘(2026-12-01) ----

  def open_duties(post) = slots.select { |slot| slot.duty? && slot.post_id == post.id }

  def at_minute(list, minute) = list.select { |slot| slot.start_minute <= minute && minute < slot.end_minute }

  test "マスの変更で休憩中の人を (B) の配置場所へ回したら、埋まっている分として数え、もう1人は入れない" do
    build_trial(inside: false)
    plan!
    carry = Post.find_by!(name: "搬入")
    a = RotationGroup.find_by!(name: "A")
    mover = a.slots_on(@date).find { |slot| slot.start_minute == 10 * 60 && slot.rest? }&.staff || a.staffs_on(@date).first
    a.schedule_overrides.create!(staff: mover, work_date: @date, start_time: Time.zone.parse("10:00"), slot_type: :duty, post: carry)
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: WorkDay.for(@date).assignments)
    at_ten = at_minute(open_duties(carry), 10 * 60)
    assert_equal [ mover.id ], at_ten.map(&:staff_id), "回した人だけ。自動でもう1人入れない"
    assert_no_double_booking
  end

  test "(B) の配置場所のコマを休憩にすると、その人のローテーションで休憩になり、その時刻の配置場所は空けたまま" do
    build_trial(inside: false)
    plan!
    carry = Post.find_by!(name: "搬入")
    slot = at_minute(open_duties(carry), 10 * 60).first
    home = RotationGroupStaff.where(work_date: @date, staff_id: slot.staff_id).where(rotation_group_id: RotationGroup.where(name: %w[A B]).ids).first.rotation_group
    home.schedule_overrides.create!(staff_id: slot.staff_id, work_date: @date, start_time: slot.start_time, slot_type: :rest, vacated_post_id: carry.id)
    RotationScheduleGenerator.new(home, date: @date, from_minute: slot.start_minute).call
    assert_empty at_minute(open_duties(carry), slot.start_minute), "抜けた時刻は空けたまま(ほかの人を自動で入れない)"
    assert slots.any? { |s| s.staff_id == slot.staff_id && s.start_minute == slot.start_minute && s.rest? && s.rotation_group_id == home.id }
    assert_empty OpenPostFiller.gaps(@date).select { |post, from, _| post == carry && from == slot.start_minute }, "わざと空けた時刻は空きとして知らせない"
    assert_no_double_booking
  end

  test "1つの班を作り直しても、ほかの班の人が入っている (B) のコマは変えない" do
    build_trial(inside: false)
    plan!
    a_ids = RotationGroup.find_by!(name: "A").staffs_on(@date).ids
    keep = ->(all) { all.select { |slot| slot.duty? && @timed_posts.map(&:id).include?(slot.post_id) && a_ids.include?(slot.staff_id) }.map { |slot| [ slot.staff_id, slot.post_id, slot.start_minute ] }.sort }
    before = keep.(slots)
    assert before.any?
    RotationScheduleGenerator.new(RotationGroup.find_by!(name: "B"), date: @date).call
    assert_equal before, keep.(slots), "ローテA の人の担当はそのまま"
    assert_no_double_booking
    assert_open_posts_covered
  end

  test "(B) の重要な配置場所には D の人を入れず、資格の要る配置場所には資格者だけを入れる(いなければ空けて知らせる)" do
    build_trial(inside: false)
    Post.find_by!(name: "搬入").update!(important: true)
    window = Post.find_by!(name: "昼窓口")
    window.post_qualification_requirements.create!(qualification: Qualification.create!(name: "救命講習"), required_count: 1)
    @staffs.each { |staff| staff.update!(grade_override: "D") }
    plan!
    assert_empty open_duties(Post.find_by!(name: "搬入")), "D の人しかいないので空けたまま"
    assert_empty open_duties(window), "資格者がいないので空けたまま"
    gap_names = OpenPostFiller.gaps(@date).map { |post, _, _| post.name }.uniq
    assert_includes gap_names, "搬入"
    assert_includes gap_names, "昼窓口"
  end

  test "1日の休憩が0になる人は出さない(最後の1コマの休憩は取らない)" do
    # 現場の始業〜終業も 8:00〜11:00(時間割は現場の終業まで作るため。RotationGroup#schedule_window)
    sites(:one).update!(start_time: "08:00", end_time: "11:00")
    Current.site = sites(:one).reload
    group = RotationGroup.create!(name: "A", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("11:00"), slot_duration_minutes: 60)
    @rotation_posts = [ place("配置1", code: "A"), place("配置2", code: "A") ]
    @timed_posts = [ place("見回り", from: "08:00", to: "11:00") ]
    attend(3)
    plan!
    @staffs.each { |staff| assert slots.any? { |slot| slot.staff_id == staff.id && slot.rest? }, "#{staff.name} の休憩が残る" }
    assert OpenPostFiller.gaps(@date).any?, "取れない時間は空きとして知らせる"
    assert group.slots_on(@date).exists?
  end

  test "班を1つだけ作り直しても(時間割を作る・人を足す)、出勤の人が時間割から抜けない" do
    build_trial(inside: false)
    plan!
    RotationScheduleGenerator.new(RotationGroup.find_by!(name: "A"), date: @date, assignments: WorkDay.for(@date).assignments).call
    assert_equal @staffs.map(&:id).sort, slots.map(&:staff_id).uniq.sort
    assert_no_double_booking
    assert_open_posts_covered
  end

  # ---- ローテーション順を守る(作り手の声 2026-12-01。本番で、仕事1コマ・休憩1コマの交互になっていた) ----

  # 作り手の実際のローテーション「池之端門入口・池之端門出口」9:00〜17:00 の形。メンバー4人
  def build_ikenohata(sequence: nil, members: 4)
    group = rotation("池門", "09:00", "17:00")
    posts = [ place("池之端門入口", code: "池門", from: "09:00", to: "16:00"), place("池之端門出口", code: "池門"),
              place("小獣館開館", code: "池門", from: "10:00", to: "10:30"), place("小獣館閉館", code: "池門", from: "16:30", to: "16:45"),
              place("観覧通路入口", code: "池門", from: "16:00", to: "16:30"), place("アイアイ(池門側)", code: "池門", from: "16:30", to: "16:45") ]
    group.update!(sequence_items: sequence || posts.map { |post| { "type" => "post", "post_id" => post.id } })
    @rotation_posts = posts.first(2)
    @timed_posts = posts.drop(2)
    attend(members)
    posts
  end

  # 人ごとの、from〜to のコマの並び(配置場所の名前か「休」)
  def flow(staff, from, to, all = slots)
    all.select { |slot| slot.staff_id == staff.id && slot.start_minute >= from && slot.start_minute < to }
       .sort_by(&:start_minute).map { |slot| slot.duty? ? slot.post.name : "休" }
  end

  test "必要な時間のあるローテーションでも、ローテーション順どおり「入口 → 出口 → 休 → 休」と回る(仕事1コマ・休憩1コマの交互にしない)" do
    build_ikenohata
    assert_whole_shape(plan!)
    all = slots
    cycle = %w[池之端門入口 池之端門出口 休 休]
    @staffs.each do |staff|
      day = flow(staff, 9 * 60, 16 * 60, all)
      # 入口の次は、いつも出口
      day.each_cons(2) { |a, b| assert_equal "池之端門出口", b, "#{staff.name}: #{day.join(' ')}" if a == "池之端門入口" }
      # 小獣館開館(10:00〜10:30)が済んだあとは、4コマの決まった回り方
      later = flow(staff, 11 * 60, 16 * 60, all)
      start = (0...4).find { |shift| later.each_with_index.all? { |name, i| name == cycle[(i + shift) % 4] } }
      assert start, "#{staff.name}: #{later.join(' ')}"
    end
    # 時間だけの配置場所(小獣館開館・観覧通路入口)には、出口を終えた人を続けて進めず、休んでいた人が入る
    # (作り手の決め 2026-12-01 の2回目。順番の続きで送ると、その前を回った人だけ仕事が長く続いたため)
    { "小獣館開館" => 9 * 60 + 30, "観覧通路入口" => 15 * 60 + 30 }.each do |name, before|
      extra = all.find { |slot| slot.duty? && slot.post.name == name }
      assert_equal [ "休" ], flow(extra.staff, before, before + 30, all), "#{name} の前のコマは休憩中"
      exit_staff = all.find { |slot| slot.duty? && slot.post.name == "池之端門出口" && slot.start_minute == before }.staff
      assert_equal [ "休" ], flow(exit_staff, before + 30, before + 60, all), "出口を終えた人は #{name} へ進まず休む"
    end
  end

  test "ローテーション順に「休憩」を挟んでいれば、必要な時間のあるローテーションでもその位置で休む" do
    # 5人で「入口 → 休憩 → 出口」なら、入口 → 休 → 出口 → 休 → 休 …(余った2人の分は、順番の最後のあとに休む)
    posts = build_ikenohata(sequence: [], members: 5)
    entrance, exit = posts.first(2)
    sequence = [ { "type" => "post", "post_id" => entrance.id }, { "type" => "rest" }, { "type" => "post", "post_id" => exit.id } ] +
               posts.drop(2).map { |post| { "type" => "post", "post_id" => post.id } }
    RotationGroup.find_by!(name: "池門").update!(sequence_items: sequence)
    assert_whole_shape(plan!)
    all = slots
    cycle = %w[池之端門入口 休 池之端門出口 休 休]
    @staffs.each do |staff|
      later = flow(staff, 11 * 60, 16 * 60, all)
      assert (0...5).any? { |shift| later.each_with_index.all? { |name, i| name == cycle[(i + shift) % 5] } }, "#{staff.name}: #{later.join(' ')}"
    end
  end

  test "必要な時間の配置場所が要らない時間は、一日中の配置場所だけのローテーションと同じ回り方になる" do
    timed = rotation("時間あり", "09:00", "17:00")
    plain = rotation("一日中", "09:00", "17:00")
    timed_posts = [ place("正門", code: "時間あり"), place("東門", code: "時間あり"), place("閉門見回", code: "時間あり", from: "16:00", to: "17:00") ]
    plain_posts = [ place("西門", code: "一日中"), place("北門", code: "一日中") ]
    timed.posts = timed_posts
    plain.posts = plain_posts
    grades = %w[S A B C]
    members = ->(prefix) { grades.map { |grade| Staff.create!(name: "#{prefix}#{grade}", grade_override: grade).tap { |s| s.work_histories.create!(work_date: @date) } } }
    timed_staffs, plain_staffs = members.("時"), members.("一")
    timed.set_staffs_on!(@date, timed_staffs.map(&:id))
    plain.set_staffs_on!(@date, plain_staffs.map(&:id))

    assert RotationScheduleGenerator.new(timed, date: @date).call
    assert RotationScheduleGenerator.new(plain, date: @date).call
    all = slots
    same = { "正門" => "1番目", "東門" => "2番目", "西門" => "1番目", "北門" => "2番目", "休" => "休" }
    timed_staffs.zip(plain_staffs).each do |a, b|
      assert_equal flow(b, 9 * 60, 16 * 60, all).map { |name| same[name] }, flow(a, 9 * 60, 16 * 60, all).map { |name| same[name] },
                   "#{a.name} と #{b.name} は同じ回り方"
    end
  end
  # ---- 休憩の偏りを縮める(作り手の声 2026-12-01。本番で、池之端門の4人の1日の休憩が 150〜270分と2時間ずれた) ----

  # 作り手の本番の登録の形(2026-12-01 の上野の現場の写し。名前は置き換え)。休憩回しは「ローテーションごと」。
  # 池之端門 9:30〜17:00(入口〈9:00〜16:00〉・出口〈9:00〜17:00〉・小獣館開館〈10:00〜10:30〉・小獣館閉館〈16:30〜16:45〉・
  # 観覧通路入口〈16:00〜16:30〉・アイアイ(池門側)〈16:30〜17:00〉)に4人。
  # 弁天門 8:30〜17:00(入口〈8:30〜16:00〉・出口・観覧通路出口〈16:00〜16:30〉・ビバリウム閉館〈16:00〜16:30〉・
  # アイアイ(弁天側)〈16:30〜17:00〉)に4人。ローテーション順は既定の並び(登録した順)。配置の画面の配置は本番と同じ
  def build_production
    ike = rotation("池之端門入口・池之端門出口", "09:30", "17:00")
    ben = rotation("弁天門入口・弁天門出口", "08:30", "17:00")
    ike_code, ben_code = ike.name, ben.name
    posts = {
      "池之端門入口" => place("池之端門入口", code: ike_code, from: "09:00", to: "16:00"),
      "池之端門出口" => place("池之端門出口", code: ike_code, from: "09:00", to: "17:00"),
      "弁天門入口" => place("弁天門入口", code: ben_code, from: "08:30", to: "16:00"),
      "弁天門出口" => place("弁天門出口", code: ben_code),
      "小獣館開館" => place("小獣館開館", code: ike_code, from: "10:00", to: "10:30"),
      "小獣館閉館" => place("小獣館閉館", code: ike_code, from: "16:30", to: "16:45"),
      "観覧通路入口" => place("観覧通路入口", code: ike_code, from: "16:00", to: "16:30"),
      "観覧通路出口" => place("観覧通路出口", code: ben_code, from: "16:00", to: "16:30"),
      "ビバリウム閉館" => place("ビバリウム閉館", code: ben_code, from: "16:00", to: "16:30"),
      "アイアイ(池門側)" => place("アイアイ(池門側)", code: ike_code, from: "16:30", to: "17:00"),
      "アイアイ(弁天側)" => place("アイアイ(弁天側)", code: ben_code, from: "16:30", to: "17:00")
    }
    %w[池之端門入口 弁天門入口 小獣館開館 小獣館閉館 ビバリウム閉館 アイアイ(弁天側)].each { |name| posts[name].update!(important: true) }
    # (ローテーションに足した順。本番の rotation_group_posts の並び)
    ike.posts = posts.values_at("池之端門入口", "池之端門出口", "小獣館開館", "小獣館閉館", "観覧通路入口", "アイアイ(池門側)")
    ben.posts = posts.values_at("弁天門入口", "弁天門出口", "観覧通路出口", "アイアイ(弁天側)", "ビバリウム閉館")
    @rotation_posts = posts.values_at("池之端門入口", "池之端門出口", "弁天門入口", "弁天門出口")
    @timed_posts = posts.values - @rotation_posts
    attend(8)
    s = @staffs
    ike.set_staffs_on!(@date, s[0..3].map(&:id))
    ben.set_staffs_on!(@date, s[4..7].map(&:id))
    assignments = posts.transform_values { [] }.transform_keys { |name| posts[name].id.to_s }
    { "池之端門入口" => s[0], "池之端門出口" => s[1], "小獣館開館" => s[2], "弁天門入口" => s[5], "弁天門出口" => s[4], "ビバリウム閉館" => s[6] }
      .each { |name, staff| assignments[posts[name].id.to_s] = [ staff.id ] }
    WorkDay.for(@date).update!(assignments:)
    [ ike, ben ]
  end

  # 人ごとの1日の休憩(分)
  def rest_minutes(staffs, all = slots)
    staffs.to_h { |staff| [ staff.name, all.select { |slot| slot.staff_id == staff.id && slot.rest? }.sum { |slot| slot.end_minute - slot.start_minute } ] }
  end

  # (直す前は 池之端門 150・180・270・240分、弁天門 270・240・240・210分)
  test "作り手の本番の形: 池之端門・弁天門とも、1日の休憩の差が1コマ(30分)以内で、配置場所が空かず、入口の次は出口" do
    groups = build_production
    groups.each { |group| assert RotationScheduleGenerator.new(group, date: @date).call }
    all = slots
    assert_rotation_posts_covered(all)
    assert_no_double_booking(all)
    assert_everyone_rests(all)
    groups.zip([ @staffs[0..3], @staffs[4..7] ]).each do |group, members|
      rests = rest_minutes(members, all)
      assert_operator rests.values.max - rests.values.min, :<=, 30, "#{group.name}: #{rests}"
      members.each do |staff|
        day = flow(staff, 0, 16 * 60, all)
        entrance = group.name.split("・").first
        day.each_cons(2) { |a, b| assert_equal group.name.split("・").last, b, "#{staff.name}: #{day.join(' ')}" if a == entrance }
      end
    end
  end

  test "時間だけの配置場所は、休んでいる人がいなければ、順番の最後を終えた人が続けて入る(空けない)" do
    group = rotation("池門", "09:00", "17:00")
    group.posts = [ place("入口", code: "池門", from: "09:00", to: "16:00"), place("出口", code: "池門"), place("見回り", code: "池門", from: "16:00", to: "16:30") ]
    attend(2)
    group.set_staffs_on!(@date, @staffs.map(&:id))
    generator = RotationScheduleGenerator.new(group, date: @date)
    assert generator.call
    at_four = slots.select { |slot| slot.start_minute == 16 * 60 && slot.duty? }
    assert_equal %w[出口 見回り], at_four.map { |slot| slot.post.name }.sort
    exit_before = slots.find { |slot| slot.start_minute == 15 * 60 + 30 && slot.duty? && slot.post.name == "出口" }
    assert_equal "見回り", at_four.find { |slot| slot.staff_id == exit_before.staff_id }.post.name, "出口を終えた人が順番の続きで入る"
    assert_no_double_booking
  end

  # ---- 特定時間の配置と通常の配置(作り手の決め 2026-12-01 の3回目。Post#spot?) ----

  test "特定時間の配置: 必要な時間がローテーションの始業〜終業の50%以下なら特定時間、ちょうど50%も特定時間、少しでも長ければ通常" do
    rotation("昼", "08:00", "18:00") # 600分
    assert place("半分", code: "昼", from: "08:00", to: "13:00").spot?, "ちょうど50%(300分)は特定時間"
    assert_not place("半分より長い", code: "昼", from: "08:00", to: "13:05").spot?, "50%より長ければ通常"
    assert place("閉館", code: "昼", from: "16:00", to: "16:30").spot?
    assert_not place("一日中", code: "昼").spot?, "一日中は通常"
    # 勤務時間の外にはみ出した分は数えない(6:00〜13:00 でも、ローテの中は 8:00〜13:00 の300分)
    assert place("朝から", code: "昼", from: "06:00", to: "13:00").spot?
    # 作り手の例: ローテ 8:30〜17:00 の弁天門入口 8:30〜16:00 は通常、ビバリウム閉館 16:00〜16:30 は特定時間
    rotation("弁天", "08:30", "17:00")
    assert_not place("弁天門入口", code: "弁天", from: "08:30", to: "16:00").spot?
    assert place("ビバリウム閉館", code: "弁天", from: "16:00", to: "16:30").spot?
  end

  test "特定時間の配置: 日をまたぐローテーション・22:00〜翌02:00 の必要な時間でも、正しく長さを比べる" do
    rotation("夜", "22:00", "06:00") # 22:00〜翌06:00 の480分
    assert place("夜の前半", code: "夜", from: "22:00", to: "02:00").spot?, "240分はちょうど50%"
    assert_not place("夜の前半より長い", code: "夜", from: "22:00", to: "02:30").spot?
    assert_not place("夜中から朝", code: "夜", from: "01:00", to: "06:00").spot?, "翌01:00〜翌06:00 の300分"
    assert place("夜中の見回り", code: "夜", from: "02:00", to: "04:00").spot?
    rotation("当務", "09:00", "09:00") # 24時間
    assert place("夜間の受付", code: "当務", from: "21:00", to: "07:00").spot?, "600分は24時間の50%以下"
    assert_not place("長い受付", code: "当務", from: "07:00", to: "23:00").spot?, "960分"
  end

  test "特定時間の配置: ローテーションに入っていない・単独で使う日・ローテーションが無い・始業終業が無いときは false" do
    assert_not place("どこにも入れない", from: "16:00", to: "16:30").spot?, "交代ありの配置は open_on? の扱い"
    assert_not place("ローテが無い", code: "無いローテ", from: "16:00", to: "16:30").spot?
    rotation("昼", "08:00", "18:00")
    solo = place("単独の日", code: "昼", from: "16:00", to: "16:30")
    solo.post_activations.find_by!(active_date: @date).update!(solo: true)
    assert_not solo.reload.spot?, "その日だけ単独で使うときはローテーションに入っていない"
    # (保存したローテーションには始業・終業の既定があるので、保存前のもので確かめる)
    assert_not Post.find_by!(name: "単独の日").tap { |post| post.post_activations.update_all(solo: false) }.reload
                   .spot?(@date, group: RotationGroup.new(name: "昼", start_time: nil, end_time: nil))
  end

  test "作り手の本番の形を自動で配置すると、特定時間の配置に名札が付かず、その分の人はローテーションの休憩回しに入り、休憩の差は30分以内" do
    groups = build_production
    result = plan!
    assert_equal :created, result.status
    assignments = WorkDay.for(@date).assignments
    @timed_posts.each { |post| assert_empty assignments[post.id.to_s], "#{post.name} に名札が付かない" }
    @rotation_posts.each { |post| assert_equal 1, assignments[post.id.to_s].size, "#{post.name} に名札が1人" }

    # ローテーションに入る人数は今までどおり(同時に要る3人＋余った人。8人を4人ずつ)
    members = groups.map { |group| group.staffs_on(@date).to_a }
    assert_equal [ 4, 4 ], members.map(&:size)
    # 名札の付かない人は、配置の画面でそのローテーションの休憩回し(「必要人数が足りない」ではない)
    posts = Post.active_on(@date).order(:id).to_a
    forecast = RestForecast.new(posts, @staffs, assignments, date: @date, unassigned: WorkDay.for(@date).unassigned_staff_ids)
    tagged = assignments.values.flatten
    members.flatten.reject { |staff| tagged.include?(staff.id) }.each do |staff|
      assert_equal :rest, forecast.destination_for(staff)&.kind, "#{staff.name} は休憩回し"
    end
    groups.each do |group|
      unit = forecast.for_post(group.posts.first)
      assert_equal 2, unit.regular_seats, "#{group.name}: 名札を付ける人数は通常の配置の2人"
      assert_equal 3, unit.seats, "#{group.name}: 同時に要る人数は特定時間の配置も数えた3人"
    end

    all = slots
    assert_rotation_posts_covered(all)
    assert_no_double_booking(all)
    assert_everyone_rests(all)
    @timed_posts.each { |post| assert all.any? { |slot| slot.duty? && slot.post_id == post.id }, "#{post.name} にはだれかが入る" }
    groups.zip(members).each do |group, list|
      rests = rest_minutes(list, all)
      assert_operator rests.values.max - rests.values.min, :<=, 30, "#{group.name}: #{rests}"
    end
  end
end
