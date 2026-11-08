require "test_helper"

# スタッフの評価 S〜D の決め方。決め方は Staff の先頭のコメント
class ScoreBookTest < ActiveSupport::TestCase
  setup { @date = Date.new(2026, 10, 30) }

  # この現場で、その日の前に days 日出勤した人。last_gap は最後の出勤が何日前か
  def staff_with(days, last_gap: 1, type: "アルバイト", grade: nil, name: "検証さん")
    staff = Staff.create!(name:, staff_type: type, grade_override: grade)
    days.times { |n| staff.work_histories.create!(work_date: @date - last_gap - n) }
    staff
  end

  def grade_of(staff, date = @date) = ScoreBook.new([ staff ], date).grade(staff)

  test "出勤日数で C(新人)・B(慣れてきた)・A(一人前)に分かれる(既定は30日と90日)" do
    assert_equal "C", grade_of(staff_with(0)).letter
    assert_equal "C", grade_of(staff_with(29)).letter
    assert_equal "B", grade_of(staff_with(30)).letter
    assert_equal "B", grade_of(staff_with(89)).letter
    a = grade_of(staff_with(90))
    assert_equal "A", a.letter
    assert_equal "一人前", a.meaning
    assert a.a_or_above?
  end

  test "その日の出勤は数えず、実際に出勤した日数を数える" do
    staff = staff_with(29)
    staff.work_histories.create!(work_date: @date)
    assert_equal 29, grade_of(staff).days
    assert_equal "C", grade_of(staff).letter
  end

  test "社員でも、この現場が初めてなら C(新人)" do
    grade = grade_of(staff_with(0, type: "社員"))
    assert_equal "C", grade.letter
    assert_equal "新人", grade.meaning
  end

  test "日数の目安は現場の設定で変えられる" do
    staff = staff_with(5)
    assert_equal "C", grade_of(staff).letter

    sites(:one).update!(grade_b_days: 2, grade_a_days: 5)
    Current.site = sites(:one).reload
    assert_equal "A", grade_of(Staff.find(staff.id)).letter
  end

  test "自動の人は、前の出勤から目安の日数(既定90日)以上あいたら1段下げる。C より下はない" do
    assert_equal "A", grade_of(staff_with(90, last_gap: 89)).letter
    dropped = grade_of(staff_with(90, last_gap: 90))
    assert_equal "B", dropped.letter
    assert dropped.dropped
    assert_equal "C", grade_of(staff_with(30, last_gap: 200)).letter
    c = grade_of(staff_with(1, last_gap: 200))
    assert_equal "C", c.letter
    assert_not c.dropped
  end

  test "あいた日数の目安も現場の設定で変えられる" do
    staff = staff_with(90, last_gap: 40)
    assert_equal "A", grade_of(staff).letter

    sites(:one).update!(grade_drop_gap_days: 30)
    Current.site = sites(:one).reload
    assert_equal "B", grade_of(Staff.find(staff.id)).letter
  end

  test "責任者はどの評価にでも手動で固定でき、固定した人は出勤日数でもあいた日数でも上げ下げしない" do
    { "S" => [ 0, 1 ], "A" => [ 2, 1 ], "B" => [ 200, 1 ], "C" => [ 120, 1 ], "D" => [ 95, 300 ] }.each do |letter, (days, gap)|
      grade = grade_of(staff_with(days, last_gap: gap, grade: letter))
      assert_equal letter, grade.letter, "#{letter} に固定"
      assert grade.manual
      assert_not grade.dropped
    end
    assert_equal "A", grade_of(staff_with(90, last_gap: 300, grade: "A")).letter, "A に固定した人は、しばらく来ていなくても下げない"
  end

  test "S と D は手で付けたときだけ。D は要注意人物" do
    d = staff_with(100, grade: "D")
    assert d.caution?
    assert ScoreBook.new([ d ], @date).caution?(d)
    assert_equal "要注意人物", grade_of(d).meaning
    assert_equal "班のリーダーを任せられる", grade_of(staff_with(0, grade: "S")).meaning
    assert_not staff_with(1000).caution?
  end

  test "下げる日数以上あいて来た人は、手で付けた人も自動の人も「久しぶり」になる" do
    auto = grade_of(staff_with(40, last_gap: 120))
    assert auto.returning
    assert_equal 120, auto.gap
    manual = grade_of(staff_with(10, last_gap: 95, grade: "S"))
    assert manual.returning
    assert_equal 95, manual.gap
    assert_not grade_of(staff_with(40, last_gap: 89)).returning
    assert_not grade_of(staff_with(0)).returning, "初めての人は久しぶりではない"
  end

  test "Staff#grade_on と同じ評価を返す" do
    staffs = [ staff_with(0), staff_with(40), staff_with(100), staff_with(100, last_gap: 120), staff_with(1, grade: "S") ]
    book = ScoreBook.new(staffs, @date)
    staffs.each { |s| assert_equal s.grade_on(@date), book.grade(s) }
    assert_equal %w[C B A B S], staffs.map { |s| book.grade(s).letter }
  end

  test "評価は、今の現場での出勤と記録だけで決まる" do
    staff = Staff.create!(name: "応援さん", staff_type: "アルバイト", grade_override: "S")
    Current.set(site: sites(:two)) do
      staff.join_current_site!
      30.times { |n| staff.work_histories.create!(work_date: @date - 1 - n) } # 現場2で30日出勤
    end

    assert_equal "S", grade_of(staff).letter, "現場1では S に固定"
    Current.set(site: sites(:two)) do
      fresh = Staff.find(staff.id)
      assert_equal "B", grade_of(fresh).letter, "現場2は自動・30日出勤"
      assert_nil fresh.grade_override
    end
  end

  test "スタッフ数が増えても勤務履歴の問い合わせは1回" do
    date = Date.current
    staffs = 5.times.map { |i| Staff.create!(name: "まとめ#{i}", staff_type: "アルバイト") }
    staffs.each { |s| s.work_histories.create!(work_date: date - 1) }

    queries = []
    callback = ->(*, payload) { queries << payload[:sql] if payload[:sql].include?("work_histories") }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      book = ScoreBook.new(staffs, date)
      staffs.each { |s| book.grade(s) }
    end

    assert_equal 1, queries.size
  end

  test "ポストごとの経験は、その日より前に勤務コマがあった日数を数える" do
    date = Date.new(2026, 10, 30)
    staff = Staff.create!(name: "経験カウント", staff_type: "アルバイト")
    other = Staff.create!(name: "未経験", staff_type: "アルバイト")
    post = posts(:one)
    group = RotationGroup.create!(name: "経験検証", start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    add = lambda do |work_date, start, slot_type = :duty|
      group.schedule_slots.create!(staff:, post: slot_type == :duty ? post : nil, work_date:, slot_type:,
        start_time: Time.zone.parse(start), end_time: Time.zone.parse(start) + 30.minutes)
    end
    add.call(date - 5, "08:00")
    add.call(date - 5, "09:00") # 同じ日に2コマでも1日
    add.call(date - 2, "08:00")
    add.call(date - 1, "08:00", :rest) # 休憩は数えない
    add.call(date, "08:00")             # 当日は数えない
    add.call(date + 1, "08:00")         # 未来も数えない

    book = ScoreBook.new([ staff, other ], date)
    assert_equal 2, book.experience(staff, post)
    assert_not book.first_time?(staff, post)
    assert book.first_time?(other, post)
    assert_equal({ post.id => 2 }, book.experiences_for(staff))
  end
end
