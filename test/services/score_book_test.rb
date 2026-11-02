require "test_helper"

class ScoreBookTest < ActiveSupport::TestCase
  test "Staff#score_on と同じスコアを返す" do
    date = Date.new(2026, 10, 30)
    veteran = Staff.create!(name: "社員さん", staff_type: "社員", score_adjustment: 1)
    recent = Staff.create!(name: "最近来た人", staff_type: "アルバイト")
    recent.work_histories.create!(work_date: date - 3)
    month = Staff.create!(name: "ひと月ぶり", staff_type: "アルバイト", score_adjustment: -1)
    month.work_histories.create!(work_date: date - 20)
    fresh = Staff.create!(name: "初日の人", staff_type: "アルバイト")
    fresh.work_histories.create!(work_date: date) # 当日の出勤は数えない

    staffs = [ veteran, recent, month, fresh ]
    book = ScoreBook.new(staffs, date)

    staffs.each { |s| assert_equal s.score_on(date), book.score(s), s.name }
    assert_equal [ 11, 8, 4, 1 ], staffs.map { |s| book.score(s) }
  end

  test "慣れ度とスコア補正は、今の現場での出勤と記録だけで決まる" do
    date = Date.new(2026, 10, 30)
    staff = Staff.create!(name: "応援さん", staff_type: "アルバイト", score_adjustment: 2)
    Current.set(site: sites(:two)) do
      staff.join_current_site!
      staff.work_histories.create!(work_date: date - 3) # 現場2では3日前に出勤
    end

    assert_equal 1 + 2, ScoreBook.new([ staff ], date).score(staff), "現場1では出勤がないので初日扱い"
    Current.set(site: sites(:two)) do
      fresh = Staff.find(staff.id)
      assert_equal 8, ScoreBook.new([ fresh ], date).score(fresh), "現場2では補正なし・直近の出勤あり"
      assert_equal 8, fresh.score_on(date)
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
      staffs.each { |s| book.score(s) }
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
