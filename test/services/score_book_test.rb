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
end
