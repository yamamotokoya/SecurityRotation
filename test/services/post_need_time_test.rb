require "test_helper"

# 配置場所の「必要な時間」(Post の先頭。2026-11-26。例外配置〈✎〉と例外専用の配置場所の代わり)。
# 空なら一日中。決めた時間と重なるコマだけ、その配置場所に人を回し、ほかのコマはその配置場所のコマを作らない
class PostNeedTimeTest < ActiveSupport::TestCase
  setup do
    @date = Date.current
    @staffs = []
    # ここでは「ローテーションごと・配置場所ごとに付ける」の現場で、班の中の回し方を確かめる(共有は最後のテスト)
    Site.update_all(shared_relief: false)
    sites(:one).reload
  end

  def active_post(name, type: "single_post", code: nil, required: 1, **attrs)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: required, **attrs)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def staff(name)
    Staff.create!(name:).tap do |s|
      s.work_histories.create!(work_date: @date)
      @staffs << s
    end
  end

  def group(name, from, to, minutes: 60, type: "multi_post")
    RotationGroup.create!(name:, rotation_type: type, start_time: Time.zone.parse(from),
                          end_time: Time.zone.parse(to), slot_duration_minutes: minutes)
  end

  def generate!(assignments: nil) = RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments:)

  def slots = ScheduleSlot.where(work_date: @date, staff_id: @staffs.map(&:id)).to_a

  # その配置場所に人が入ったコマの始まり(「11:00」「翌01:00」)
  def duty_labels(post) = slots.select { |slot| slot.duty? && slot.post_id == post.id }.map(&:start_minute).uniq.sort.map { |m| ShiftClock.label(m) }

  def assert_no_double_booking
    double = slots.group_by { |slot| [ slot.staff_id, slot.start_minute ] }.select { |_, list| list.size > 1 }
    assert_empty double, "同じ人が同じ時間に二重に入らない"
  end

  # ---- 配置場所の登録 ----

  test "必要な時間は「11:00」〜「14:00」で決め、空なら一日中。終わりが始まり以前なら次の日の時刻" do
    post = Post.create!(name: "お昼の窓口", rotation_type: "single_post", need_start: "11:00", need_end: "14:00")
    assert_equal [ 11 * 60, 14 * 60 ], [ post.need_start_minute, post.need_end_minute ]
    assert_equal "11:00〜14:00", post.need_label
    assert_equal [ "11:00", "14:00" ], [ post.need_start, post.need_end ]

    post.update!(need_start: "22:00", need_end: "02:00")
    assert_equal [ 22 * 60, 26 * 60 ], [ post.need_start_minute, post.need_end_minute ]
    assert_equal "22:00〜翌02:00", post.need_label
    assert_equal "02:00", post.need_end, "画面には時刻だけを出す"

    post.update!(need_start: "", need_end: "")
    assert post.all_day?
    assert_nil post.need_label
  end

  test "必要な時間の片方だけ・形の違う時刻は保存しない" do
    post = Post.create!(name: "検証の窓口", rotation_type: "single_post")
    assert_not post.update(need_start: "11:00", need_end: "")
    assert_match "両方入れてください", post.errors.full_messages.join
    assert_not post.update(need_start: "25:00", need_end: "26:00")
    assert post.reload.all_day?
  end

  test "コマと少しでも重なれば要る。夜勤のコマ(翌01:00 は 25:00)とも、日をまたいだ同じ時刻として比べる" do
    lunch = Post.new(need_start_minute: 11 * 60, need_end_minute: 14 * 60)
    assert lunch.needed_between?(11 * 60, 11 * 60 + 30)
    assert lunch.needed_between?(10 * 60 + 45, 11 * 60 + 15), "少しでも重なれば要る"
    assert_not lunch.needed_between?(14 * 60, 14 * 60 + 30)
    assert_not lunch.needed_between?(9 * 60, 10 * 60)

    early = Post.new(need_start_minute: 60, need_end_minute: 3 * 60) # 01:00〜03:00
    assert early.needed_between?(25 * 60, 26 * 60), "夜勤の翌01:00 のコマ"
    assert_not early.needed_between?(23 * 60, 24 * 60)
    assert Post.new.needed_between?(0, 30), "決めていなければ一日中"
  end

  # ---- 時間割 ----

  # どのローテーションにも組み込まない配置場所は、専用の人を取らず、その時間に休憩中の人が入る(OpenPostFiller。2026-12-01 の決め)
  test "交代ありの配置: 必要な時間だけ、ローテーションで休憩中の人が入り、ほかのコマは配置場所のコマを作らない" do
    group("正面", "08:00", "12:00")
    active_post("正門", type: "multi_post", code: "正面")
    window = active_post("お昼の窓口", need_start: "09:00", need_end: "11:00")
    3.times { |i| staff("正面#{i + 1}") }

    assert generate!.all? { |result| result[:success] }
    assert_equal %w[09:00 10:00], duty_labels(window)
    assert slots.none? { |slot| slot.post_id == window.id && (slot.start_minute < 9 * 60 || slot.start_minute >= 11 * 60) }, "必要な時間の外は入らない"
    assert_no_double_booking
  end

  test "ローテーション: 必要な時間の外の配置場所には入らず、その分の人は休憩に回る(ほかの配置場所は埋まる)" do
    group("正面", "08:00", "12:00")
    gate = active_post("正門", type: "multi_post", code: "正面")
    window = active_post("閉館の見回り", type: "multi_post", code: "正面", need_start: "11:00", need_end: "12:00")
    3.times { |i| staff("正面#{i + 1}") }

    assert generate!.all? { |result| result[:success] }
    assert_equal %w[08:00 09:00 10:00 11:00], duty_labels(gate), "一日中の配置場所は毎コマ埋まる"
    assert_equal %w[11:00], duty_labels(window)
    (8..10).each do |hour|
      at = slots.select { |slot| slot.start_minute == hour * 60 }
      assert_equal 2, at.count(&:rest?), "#{hour}:00 は見回りの席が無いので2人休む"
    end
    assert_no_double_booking
  end

  test "交代なしの配置: 必要な時間の外は待機になる(休憩の数に入れない)" do
    group("救護室", "08:00", "12:00", type: "fixed")
    aid = active_post("救護室", type: "fixed", need_start: "10:00", need_end: "12:00")
    nurse = staff("救護の人")

    assert generate!.all? { |result| result[:success] }
    assert_equal %w[10:00 11:00], duty_labels(aid)
    assert_equal 2, slots.count { |slot| slot.staff_id == nurse.id && slot.standby? }
    assert_equal 0, slots.count { |slot| slot.staff_id == nurse.id && slot.rest? }
  end

  test "夜勤: 「01:00〜03:00」は夜勤の翌01:00〜翌03:00 のコマにだけ入る" do
    group("夜勤", "22:00", "06:00")
    active_post("夜間の正門", type: "multi_post", code: "夜勤")
    patrol = active_post("夜間巡回", need_start: "01:00", need_end: "03:00")
    3.times { |i| staff("夜勤#{i + 1}") }

    assert generate!.all? { |result| result[:success] }
    assert_equal %w[翌01:00 翌02:00], duty_labels(patrol)
    assert_no_double_booking
  end

  test "休憩回しを共有する現場でも、必要な時間の外の配置場所の席は作らず、休憩はそろう" do
    Site.update_all(shared_relief: true)
    sites(:one).reload
    group("正面", "08:00", "12:00")
    group("搬入口", "08:00", "12:00", type: "single_post")
    %w[正門 受付].each { |name| active_post(name, type: "multi_post", code: "正面") }
    dock = active_post("搬入口", need_start: "10:00", need_end: "12:00")
    5.times { |i| staff("共有#{i + 1}") }

    assert generate!.all? { |result| result[:success] }
    assert_equal %w[10:00 11:00], duty_labels(dock)
    rests = @staffs.to_h { |s| [ s.name, slots.count { |slot| slot.staff_id == s.id && slot.rest? } ] }
    assert_operator rests.values.max - rests.values.min, :<=, 1, "休憩の差はコマ1つ以内: #{rests}"
    assert_no_double_booking
  end

  test "前に例外専用だった配置場所も、その日に必要にすれば、ふつうの配置場所として時間割に入る" do
    group("臨時の窓口", "08:00", "10:00", type: "single_post")
    spare = active_post("臨時の窓口", exception_only: true)
    staff("臨時の人")

    assert generate!.all? { |result| result[:success] }
    assert_equal %w[08:00 09:00], duty_labels(spare)
  end

  # ---- 交代なしの配置の休憩の時間(2026-11-26。作り手の決め 案1) ----

  test "休憩の時間は交代なしの配置だけで決められ、ほかの型では空に戻る" do
    window = Post.create!(name: "お昼に閉める窓口", rotation_type: "fixed", break_start: "12:00", break_end: "13:00")
    assert_equal "12:00〜13:00", window.break_label
    assert_not window.update(break_start: "12:00", break_end: "")
    assert_match "休憩の時間は", window.errors.full_messages.join

    window.reload.update!(rotation_type: "single_post")
    assert_nil window.break_label, "交代なしの配置でなくなったら空に戻す"
    gate = Post.create!(name: "検証の門", rotation_type: "single_post", break_start: "12:00", break_end: "13:00")
    assert_nil gate.break_label
  end

  test "休憩にするコマは、休憩の始まりが入っているコマから休憩の長さの分だけ(倍にも0にもしない)" do
    hourly = (8..17).map { |h| [ h * 60, (h + 1) * 60 ] }
    labels = ->(post) { post.break_slot_minutes(hourly).sort.map { |m| ShiftClock.label(m) } }
    window = ->(from, to) { Post.new(rotation_type: "fixed", break_start: from, break_end: to).tap(&:valid?) }

    assert_equal %w[12:00], labels.(window.("12:30", "13:30")), "境目にかかっても、始まりの入っているコマだけ(13:00 は仕事)"
    assert_equal %w[12:00], labels.(window.("12:00", "13:00"))
    assert_equal %w[12:00], labels.(window.("12:00", "12:20")), "20分の休憩でも、始まりの入っているコマを休憩にする(0にしない)"
    assert_equal %w[12:00 13:00], labels.(window.("12:00", "13:30")), "足りなければ多めに1コマ"
    assert_empty Post.new(rotation_type: "fixed").break_slot_minutes(hourly), "決めていなければ休憩にしない"
    assert window.("12:30", "13:30").break_overlaps?(13 * 60, 14 * 60), "表では、休憩の時間に重なる行と分かる"
  end

  test "交代なしの配置: 休憩の時間はその人の休憩になり、配置場所は空く(必要な時間と組み合わせられる)" do
    group("お昼に閉める窓口", "08:00", "18:00", type: "fixed")
    window = active_post("お昼に閉める窓口", type: "fixed", need_start: "09:00", need_end: "17:00", break_start: "12:00", break_end: "13:00")
    clerk = staff("窓口の人")
    staff("ほかの人") # 交代の人は入らない(交代なしの配置には休憩要員を付けない)

    assert generate!.all? { |result| result[:success] }
    assert_equal %w[09:00 10:00 11:00 13:00 14:00 15:00 16:00], duty_labels(window)
    mine = slots.select { |slot| slot.staff_id == clerk.id }
    rest = mine.select(&:rest?).map { |slot| ShiftClock.label(slot.start_minute) }
    standby = mine.select(&:standby?).map { |slot| ShiftClock.label(slot.start_minute) }
    assert_equal %w[12:00], rest, "休憩の時間は休憩"
    assert_equal %w[08:00 17:00], standby, "必要な時間の外は待機(休憩の数に入れない)"
    assert slots.none? { |slot| slot.duty? && slot.post_id == window.id && slot.start_minute == 12 * 60 }, "休憩の時間は誰も入らない"
  end

  test "夜勤の交代なしの配置: 「02:00〜03:00」の休憩は夜勤の翌02:00 のコマ" do
    group("夜間の受付", "22:00", "06:00", type: "fixed")
    desk = active_post("夜間の受付", type: "fixed", break_start: "02:00", break_end: "03:00")
    night = staff("夜の受付")

    assert generate!.all? { |result| result[:success] }
    rest = slots.select { |slot| slot.staff_id == night.id && slot.rest? }.map { |slot| ShiftClock.label(slot.start_minute) }
    assert_equal %w[翌02:00], rest
    assert_not_includes duty_labels(desk), "翌02:00"
  end

  test "前に例外専用だった配置場所は、不要な日にローテーションを作らない(時間割に入れない古い配置場所)" do
    group("正門", "08:00", "10:00", type: "single_post")
    active_post("正門")
    Post.create!(name: "臨時の古い場所", rotation_type: "single_post", exception_only: true)
    staff("正門の人")

    assert generate!.all? { |result| result[:success] }
    assert_nil RotationGroup.find_by(name: "臨時の古い場所")
  end
end
