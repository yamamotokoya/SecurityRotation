require "test_helper"

class RestHistoryTest < ActiveSupport::TestCase
  include RecordTestHelper

  setup do
    # フィクスチャのコマがある今日とは重ねない日付
    @today = Date.current + 30
    @group = record_group("A班")
    @gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post")
    @suzuki = Staff.create!(name: "鈴木", employee_number: "S001")
    @tanaka = Staff.create!(name: "田中", employee_number: "S002")
    @sato = Staff.create!(name: "佐藤", employee_number: "S003")
  end

  # その日、班の人に 9:00〜13:00(4時間)の勤務を入れる。終わりの rest 分は休憩、それまでは持ち場
  def attend(date, rests, group: @group, post: @gate)
    rests.each do |staff, rest|
      record_slot(group, staff, "09:00", clock_after(9 * 60, 240 - rest), date:, post:) if rest < 240
      record_slot(group, staff, clock_after(13 * 60, -rest), "13:00", date:, type: :rest) if rest.positive?
    end
  end

  def clock_after(minute, plus) = format("%02d:%02d", *(minute + plus).divmod(60))

  def history = RestHistory.new(@today)

  test "その日の時間割に出てくる人を、班の割合で見込んだ休憩との差と一緒に出す" do
    attend(@today, { @suzuki => 0, @tanaka => 0, @sato => 0 })
    attend(@today - 1, { @suzuki => 0, @tanaka => 30, @sato => 60 })

    # 3人とも4時間。班の割合は 90分 ÷ 720分 なので、4時間の見込みは30分
    day = history.for(@suzuki).days.sole
    assert_equal [ @today - 1, 0, 240, 30, -30, [ "A班" ] ],
                 [ day.work_date, day.rest_minutes, day.work_minutes, day.expected_rest_minutes, day.difference_minutes, day.group_names ]
    assert_equal 0, history.for(@tanaka).difference_total
    assert_equal 30, history.for(@sato).difference_total
  end

  test "勤務時間に合わせて比べ、短い時間の人がいつも少ないとは出ない" do
    attend(@today, { @suzuki => 0, @tanaka => 0 })
    # 田中は4時間で休憩30分、鈴木は8時間で休憩60分。どちらも勤務の8分の1
    attend(@today - 1, { @tanaka => 30 })
    record_slot(@group, @suzuki, "09:00", "16:00", date: @today - 1, post: @gate)
    record_slot(@group, @suzuki, "16:00", "17:00", date: @today - 1, type: :rest)

    tanaka = history.for(@tanaka).days.sole
    suzuki = history.for(@suzuki).days.sole
    assert_equal [ 240, 30, 0 ], [ tanaka.work_minutes, tanaka.expected_rest_minutes, tanaka.difference_minutes ]
    assert_equal [ 480, 60, 0 ], [ suzuki.work_minutes, suzuki.expected_rest_minutes, suzuki.difference_minutes ]
    assert_empty history.below_average
  end

  test "割合は1人ずつの割合の平均ではなく、班全体の休憩の合計 ÷ 勤務時間の合計で出し、分は四捨五入した整数にする" do
    attend(@today, { @suzuki => 0 })
    # 鈴木は4時間で休憩なし。田中は1時間だけの応援で、その半分が休憩
    attend(@today - 1, { @suzuki => 0 })
    record_slot(@group, @tanaka, "09:00", "09:30", date: @today - 1, post: @gate)
    record_slot(@group, @tanaka, "09:30", "10:00", date: @today - 1, type: :rest)

    # 割合は 30分 ÷ 300分。鈴木の見込みは 240 × 0.1 = 24分(1人ずつの割合の平均 0.25 なら60分になる)
    day = history.for(@suzuki).days.sole
    assert_equal [ 24, -24 ], [ day.expected_rest_minutes, day.difference_minutes ]
    assert_kind_of Integer, day.expected_rest_minutes
    assert_kind_of Integer, history.for(@suzuki).difference_total
  end

  test "休憩と待機を、休憩として数える(時間割の休憩の合計と同じ数え方)" do
    attend(@today, { @suzuki => 0, @tanaka => 0 })
    attend(@today - 1, { @tanaka => 30 })
    record_slot(@group, @suzuki, "09:00", "12:30", date: @today - 1, post: @gate)
    record_slot(@group, @suzuki, "12:30", "13:00", date: @today - 1, type: :standby)

    assert_equal 30, history.for(@suzuki).days.sole.rest_minutes
    assert_equal 0, history.for(@suzuki).difference_total
  end

  test "その人の直近5回の出勤だけをさかのぼる(日数ではなく出勤の回数)" do
    attend(@today, { @suzuki => 0, @tanaka => 0 })
    # 古い2回は鈴木の休憩が多く、新しい5回は少ない。出勤は1日おきで、日数では10日より前になる
    dates = (1..7).map { |n| @today - (n * 2) }
    dates.first(5).each { |date| attend(date, { @suzuki => 0, @tanaka => 60 }) }
    dates.last(2).each { |date| attend(date, { @suzuki => 60, @tanaka => 0 }) }

    entry = history.for(@suzuki)
    assert_equal dates.first(5).sort, entry.days.map(&:work_date)
    assert_equal 5, entry.attendance_count
    assert_equal(-150, entry.difference_total)
  end

  test "さかのぼるのは対象の日の180日前まで" do
    attend(@today, { @suzuki => 0, @tanaka => 0 })
    attend(@today - 180, { @suzuki => 0, @tanaka => 60 })
    attend(@today - 181, { @suzuki => 0, @tanaka => 60 })

    assert_equal [ @today - 180 ], history.for(@suzuki).days.map(&:work_date)
  end

  test "その日とその日より後の時間割は数えない" do
    attend(@today, { @suzuki => 0, @tanaka => 60 })
    attend(@today + 1, { @suzuki => 0, @tanaka => 60 })

    assert history.for(@suzuki).first_time?
  end

  test "出勤が5回に満たない人は、ある分だけ数える" do
    attend(@today, { @suzuki => 0, @tanaka => 0 })
    attend(@today - 3, { @suzuki => 0, @tanaka => 60 })
    attend(@today - 9, { @suzuki => 0, @tanaka => 40 })

    entry = history.for(@suzuki)
    assert_equal 2, entry.attendance_count
    assert_equal(-50, entry.difference_total)
  end

  test "初めての人は0回で、休憩が少なめの人には出さない" do
    attend(@today, { @suzuki => 0, @tanaka => 0 })
    attend(@today - 1, { @tanaka => 60 })

    entry = history.for(@suzuki)
    assert entry.first_time?
    assert_equal [ 0, 0 ], [ entry.difference_total, entry.heavy_slots_total ]
    assert_not_includes history.below_average.map(&:staff), @suzuki
  end

  test "直近の休憩が見込みより少ない人だけを、少ない順に出す" do
    attend(@today, { @suzuki => 0, @tanaka => 0, @sato => 0 })
    attend(@today - 1, { @suzuki => 30, @tanaka => 0, @sato => 90 })
    attend(@today - 2, { @suzuki => 0, @tanaka => 30, @sato => 60 })

    # 3人とも4時間なので、見込みは班の平均と同じ
    # 1日目 見込み40: 鈴木 -10・田中 -40・佐藤 +50 / 2日目 見込み30: 鈴木 -30・田中 0・佐藤 +30
    assert_equal [ @tanaka, @suzuki ], history.below_average.map(&:staff)
    assert_equal [ -40, -40 ], history.below_average.map(&:difference_total)
  end

  test "その日の時間割にいない人は出さない" do
    attend(@today, { @suzuki => 0 })
    attend(@today - 1, { @suzuki => 60, @tanaka => 0 })

    assert_equal [ @suzuki ], history.entries.map(&:staff)
    assert_nil history.for(@tanaka)
  end

  test "負担度2以上の配置場所に入ったコマだけを数え、負担度を設定していない配置場所は1(普通)として数えない" do
    heavy = Post.create!(name: "炎天下の誘導", required_count: 1, rotation_type: "single_post", burden: 2)
    hardest = Post.create!(name: "交差点", required_count: 1, rotation_type: "single_post", burden: 3)
    lighter = Post.create!(name: "受付", required_count: 1, rotation_type: "single_post", burden: 1.5)
    attend(@today, { @suzuki => 0 })
    attend(@today - 1, { @suzuki => 0 }, post: heavy)
    record_slot(@group, @suzuki, "11:00", "12:00", date: @today - 1, post: hardest)
    record_slot(@group, @suzuki, "12:00", "13:00", date: @today - 1, post: lighter)
    attend(@today - 2, { @suzuki => 0 }) # 負担度の設定なし
    record_slot(@group, @suzuki, "11:00", "12:00", date: @today - 2, post: heavy)

    entry = history.for(@suzuki)
    assert_equal [ 1, 2 ], entry.days.map(&:heavy_slots)
    assert_equal 3, entry.heavy_slots_total
  end

  test "複数の班に入った日は、入った班ぜんぶの人をまとめて1つの割合にする" do
    other = record_group("B班")
    attend(@today, { @suzuki => 0 })
    attend(@today - 1, { @suzuki => 0, @tanaka => 60 })
    attend(@today - 1, { @sato => 90 }, group: other)
    record_slot(other, @suzuki, "13:00", "14:00", date: @today - 1, post: @gate)

    day = history.for(@suzuki).days.sole
    assert_equal [ "A班", "B班" ], day.group_names.sort
    # 休憩 150分 ÷ 勤務 780分(鈴木 300・田中 240・佐藤 240)。鈴木の見込みは 300 × 150 ÷ 780 = 57.7 → 58分
    assert_equal [ 300, 58, -58 ], [ day.work_minutes, day.expected_rest_minutes, day.difference_minutes ]
  end

  test "夜勤で日をまたぐ休憩も、始まった日の分として長さどおりに数える" do
    night = record_group("夜勤班", start_at: "22:00", end_at: "06:00")
    record_slot(night, @suzuki, "22:00", "23:00", date: @today, post: @gate)
    record_slot(night, @suzuki, "22:00", "23:00", date: @today - 1, post: @gate)
    record_slot(night, @tanaka, "22:00", "23:00", date: @today - 1, post: @gate)
    record_slot(night, @suzuki, "23:30", "00:30", date: @today - 1, type: :rest)
    record_slot(night, @tanaka, "01:00", "03:00", date: @today - 1, type: :rest, next_day: true)

    entry = history.for(@suzuki)
    assert_equal [ @today - 1 ], entry.days.map(&:work_date)
    # 鈴木は勤務120分・休憩60分、田中は勤務180分・休憩120分。割合 180 ÷ 300 で、鈴木の見込みは72分
    day = entry.days.sole
    assert_equal [ 60, 120, 72, -12 ], [ day.rest_minutes, day.work_minutes, day.expected_rest_minutes, entry.difference_total ]
  end

  test "ほかの現場で入った日は、出勤にも平均にも数えない" do
    attend(@today, { @suzuki => 0 })
    attend(@today - 1, { @suzuki => 0, @tanaka => 60 })
    Current.set(site: sites(:two)) do
      group = record_group("別の現場の班")
      record_slot(group, @suzuki, "09:00", "10:00", date: @today - 2)
      record_slot(group, @sato, "10:00", "12:00", date: @today - 1, type: :rest)
      record_slot(group, @suzuki, "09:00", "10:00", date: @today)
    end

    entry = history.for(@suzuki)
    assert_equal [ @today - 1 ], entry.days.map(&:work_date)
    assert_equal(-30, entry.difference_total)
  end

  test "ほかの会社のデータを読まず、現場が決まっていなければ何も出さない" do
    attend(@today, { @suzuki => 0 })
    attend(@today - 1, { @suzuki => 0, @tanaka => 60 })
    Current.set(site: sites(:other)) do
      group = record_group("別の会社の班")
      outsider = Staff.create!(name: "別の会社の人")
      record_slot(group, outsider, "09:00", "10:00", date: @today)
      record_slot(group, outsider, "09:00", "10:00", date: @today - 1)
    end

    assert_equal [ @suzuki ], history.entries.map(&:staff)
    assert_equal [ "別の会社の人" ], Current.set(site: sites(:other)) { RestHistory.new(@today).entries.map { |entry| entry.staff.name } }
    Current.set(site: nil) { assert_empty RestHistory.new(@today).entries }
  end

  test "既定では編集中の日を見る" do
    attend(@today, { @suzuki => 0 })
    attend(@today - 1, { @suzuki => 0, @tanaka => 60 })

    Current.set(work_date: @today) { assert_equal [ @suzuki ], RestHistory.new.below_average.map(&:staff) }
  end
end
