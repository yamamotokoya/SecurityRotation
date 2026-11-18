require "test_helper"

# 時間割の画面で、どのコマにも経験者がいるかを知らせる(条件は ExperienceShortageBook の先頭)
class ExperienceShortageMessagesTest < ActionView::TestCase
  tests RotationGroupsHelper

  setup do
    @date = Date.current + 200
    Current.work_date = @date
  end

  # 1つの配置場所を、渡した人だけで回す班(人数 = 必要人数なら、全員が1日その配置場所に入る)
  def group_with_post(name, people, required: people.size, important: false, min_a: 0, from: "08:00", to: "10:00", minutes: 30)
    group = RotationGroup.create!(name:, rotation_type: "single_post", start_time: Time.zone.parse(from), end_time: Time.zone.parse(to), slot_duration_minutes: minutes)
    post = Post.create!(name: "#{name}の持ち場", required_count: required, rotation_type: "single_post", important:, min_a_count: min_a)
    group.posts << post
    group.set_staffs_on!(@date, people.map(&:id))
    RotationScheduleGenerator.new(group, date: @date).call
    [ group, post ]
  end

  def staff(name, grade: "B") = Staff.create!(name:, grade_override: grade)

  # その配置場所の経験(前の日に入った記録)を付ける
  def experienced!(staff, post)
    group = RotationGroup.create!(name: "前の日の班#{staff.id}-#{post.id}")
    group.schedule_slots.create!(work_date: @date - 1, staff:, post:, start_time: "08:00", end_time: "09:00", slot_type: :duty)
  end

  def shortages(group)
    @experience_shortage_books = nil
    experience_shortages_for(group, @date)
  end

  test "2人の配置場所に、ここが初めての人だけが入る時間を知らせ、経験者が1人いれば知らせない" do
    a = staff("初めて1")
    b = staff("初めて2")
    group, post = group_with_post("正面ゲート", [ a, b ])
    assert_equal [ "08:00〜10:00 の「正面ゲートの持ち場」（2名）は、ここが初めての人だけです" ], shortages(group)

    experienced!(a, post)
    assert_empty shortages(group)
  end

  test "2人の配置場所に C・D の人だけが入る時間を知らせ、初めてでもあれば1行にまとめる" do
    c = staff("新人", grade: "C")
    d = staff("要注意", grade: "D")
    group, post = group_with_post("搬入口", [ c, d ])
    assert_equal [ "08:00〜10:00 の「搬入口の持ち場」（2名）は、ここが初めての C・D の人だけです" ], shortages(group)

    experienced!(c, post)
    experienced!(d, post)
    assert_equal [ "08:00〜10:00 の「搬入口の持ち場」（2名）は、C・D の人だけです" ], shortages(group)
  end

  test "重要な配置場所に C・D の人だけが入る時間を知らせ、B以上が入れば知らせない" do
    group, = group_with_post("重要ゲート", [ staff("新人", grade: "C") ], important: true)
    assert_equal [ "08:00〜10:00 の「重要ゲートの持ち場」（重要）は、C・D の人だけです" ], shortages(group)

    other, = group_with_post("重要ゲート2", [ staff("ふつう", grade: "B") ], important: true)
    assert_empty shortages(other)
  end

  test "「A以上が1人は必要」の配置場所に A以上がいない時間を知らせ、A以上が入れば知らせない" do
    group, = group_with_post("受付", [ staff("ふつう", grade: "B") ], min_a: 1)
    assert_equal [ "08:00〜10:00 の「受付の持ち場」（A以上 1名必要）に A以上の人がいません" ], shortages(group)

    other, = group_with_post("受付2", [ staff("頼れる人", grade: "A") ], min_a: 1)
    assert_empty shortages(other)
  end

  test "A以上が2人要る配置場所に A以上が1人なら「足りません」" do
    group, = group_with_post("正門", [ staff("頼れる人", grade: "S"), staff("ふつう", grade: "B") ], min_a: 2)
    assert_includes shortages(group), "08:00〜10:00 の「正門の持ち場」（A以上 2名必要）は A以上が足りません"
  end

  test "1人の配置場所に初めての人が1人で入るのは知らせない" do
    group, = group_with_post("駐車場", [ staff("初めての人", grade: "C") ])
    assert_empty shortages(group)
  end

  test "交代で A以上が抜ける時間だけを、続く時間はまとめて知らせる" do
    a = staff("頼れる人", grade: "A")
    b = staff("ふつう", grade: "B")
    group, = group_with_post("受付", [ a, b ], required: 1, min_a: 1)

    b_times = group.slots_on(@date).duty.where(staff: b).map(&:time_range_label)
    assert_equal [ "#{b_times.join('、')} の「受付の持ち場」（A以上 1名必要）に A以上の人がいません" ], shortages(group)
  end

  test "ほかの班から例外配置で A以上が入った時間は、時間の重なりで数えて知らせない" do
    group, post = group_with_post("受付", [ staff("ふつう", grade: "B") ], min_a: 1, minutes: 60)
    helper_group, = group_with_post("応援の班", [ staff("頼れる人", grade: "A") ], minutes: 30)
    helper_group.schedule_overrides.create!(staff: helper_group.staffs_on(@date).first, start_time: Time.zone.parse("08:30"), work_date: @date, slot_type: :duty, post:)
    RotationScheduleGenerator.new(helper_group, date: @date).call

    assert_equal [ "08:00〜08:30、09:00〜10:00 の「受付の持ち場」（A以上 1名必要）に A以上の人がいません" ], shortages(group)
    assert_empty shortages(helper_group), "ほかの班の配置場所は、この班の人が入った時間だけを見る(その時間は足りている)"
  end

  test "夜勤の翌日の時間は「翌」を付けて出す" do
    group, = group_with_post("夜間受付", [ staff("ふつう", grade: "B") ], min_a: 1, from: "22:00", to: "06:00", minutes: 60)
    assert_equal [ "22:00〜翌06:00 の「夜間受付の持ち場」（A以上 1名必要）に A以上の人がいません" ], shortages(group)
  end

  test "班が多くても、経験者の知らせの読み込みの回数は増えない" do
    count_queries = lambda do |groups|
      @experience_shortage_books = nil
      queries = 0
      counter = ->(*, payload) { queries += 1 unless payload[:name] == "SCHEMA" || payload[:cached] }
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { groups.each { |group| experience_shortages_for(group, @date) } }
      queries
    end
    build = ->(prefix, size) { size.times.map { |i| group_with_post("#{prefix}#{i}", [ staff("#{prefix}人#{i}") ], min_a: 1, minutes: 15).first } }

    few = build.("少", 2)
    few_queries = count_queries.(few)
    assert_equal few_queries, count_queries.(few + build.("多", 8)), "2班でも10班でも同じ回数"
  end

  test "知らせは資格者の休憩中と同じ弱い見た目で出す" do
    group, = group_with_post("受付", [ staff("ふつう", grade: "B") ], min_a: 1)
    board = { rotation_group: group, schedule_slots: group.slots_on(@date).to_a }
    assert_equal [ [ "08:00〜10:00 の「受付の持ち場」（A以上 1名必要）に A以上の人がいません", "qual-status qual-status-resting" ] ],
                 group_caution_messages(board, nil)
  end

  test "班をまたいで休憩回しを共有する班・「配置場所は固定」の班も、その時間に入っている人で数える" do
    Site.update_all(shared_relief: true)
    gate = Post.create!(name: "共有の受付", required_count: 1, rotation_type: "single_post", min_a_count: 1).tap { |p| p.post_activations.create!(active_date: @date) }
    lot = Post.create!(name: "共有の駐車場", required_count: 1, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: @date) }
    RotationGroup.create!(name: "固定の班", rotation_type: "multi_post", rotation_style: :stay)
    stay = Post.create!(name: "固定の正門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "固定の班", min_a_count: 1)
      .tap { |p| p.post_activations.create!(active_date: @date) }
    people = [ staff("頼れる人", grade: "A"), staff("頼れる人2", grade: "S"), *3.times.map { |i| staff("ふつう#{i}") } ]
    people.each { |person| person.work_histories.create!(work_date: @date) }
    result = StaffAllocator.new(posts: [ gate, lot, stay ], staffs: people, date: @date).call
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)

    [ gate, stay ].each do |post|
      group = ScheduleSlot.where(work_date: @date, post:).first.rotation_group
      lacking = ScheduleSlot.where(work_date: @date, post:, slot_type: :duty).includes(:staff).reject { |slot| %w[A S].include?(slot.staff.grade_override) }
      expected = lacking.sort_by(&:start_minute).map(&:time_range_label)
      messages = shortages(group).grep(/「#{post.name}」/)
      if expected.empty?
        assert_empty messages, post.name
      else
        assert_equal 1, messages.size, "#{post.name}: #{messages}"
        # 時間が多いときは6つまで並べて「ほか◯回」になるので、はじめの時間だけをくらべる
        assert messages.first.start_with?(expected.first.split("〜").first), "#{post.name}: #{messages}"
      end
    end
  end
end
