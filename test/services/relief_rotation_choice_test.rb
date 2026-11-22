require "test_helper"

# 交代ありの配置ごとの「休憩に入る休憩回し」(Post#relief_rotation_group。ROADMAP 2-16 の2)。
# 「現場全体」(既定)か「◯◯ローテーション」を選べ、選ぶとそのローテーションの休憩回しだけが入る
class ReliefRotationChoiceTest < ActiveSupport::TestCase
  setup do
    @day = Date.current + 9
    Current.work_date = @day
    @west = rotation("西園")
    @west_posts = %w[西1 西2 西3].map { |name| post(name, code: "西園") }
    @east = rotation("東園")
    @east_posts = %w[東1 東2 東3].map { |name| post(name, code: "東園") }
    @office = post("西園本部", type: "single_post")
    @gate = post("東口", type: "single_post")
    # 必要人数 8 に、余った人 3
    @staffs = 11.times.map { |i| attend("出勤#{i + 1}") }
  end

  def rotation(name, minutes: 30)
    RotationGroup.create!(name:, rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: minutes)
  end

  def post(name, type: "multi_post", code: nil)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, base_post: true)
  end

  def attend(name) = Staff.create!(name:, staff_type: "アルバイト").tap { |staff| staff.work_histories.create!(work_date: @day) }

  def slots = ScheduleSlot.where(work_date: @day)

  def records = SharedReliefScheduler.shared_records(Current.site.id, @day)

  def group_ids(*names) = RotationGroup.where(name: names).ids.sort

  def build! = assert_equal(:created, DailyPlanBuilder.new(date: @day).call.status)

  def assert_no_double_booking
    double = slots.group_by { |slot| [ slot.staff_id, slot.start_time ] }.select { |_, list| list.size > 1 }
    assert_empty double, "同じ人が同じ時間に二重に入らない"
  end

  test "選ばない(既定)なら「現場全体」で、交代ありの配置も含めて全部で休憩回しを共有する" do
    assert_nil @office.relief_rotation_group
    assert_equal "現場全体", @office.relief_label
    build!

    assert_equal [ group_ids("西園", "東園", "西園本部", "東口") ], records.map { |record| record["group_ids"].sort }
  end

  test "西園本部が西園ローテーションを選ぶと、西園の休憩回しだけが入り、東園の休憩回しは入らない" do
    @office.update!(relief_rotation_group: @west)
    build!

    west_record = records.find { |record| record["group_ids"].sort == group_ids("西園", "西園本部") }
    east_record = records.find { |record| record["group_ids"].sort == group_ids("東園", "東口") }
    assert west_record && east_record, "西園と西園本部、東園と東口でまとまる: #{records}"
    office_people = slots.where(post: @office).distinct.pluck(:staff_id)
    assert_empty office_people & east_record["reliever_ids"], "東園の休憩回しは西園本部に入らない"
    assert_empty office_people & east_record["regulars"].values.flatten, "東園の人は西園本部に入らない"
    assert slots.where(staff_id: west_record["reliever_ids"], post: @office, slot_type: :duty).exists?, "西園の休憩回しが西園本部に入る"
    office_regular = west_record["regulars"][RotationGroup.find_by!(name: "西園本部").id.to_s].sole
    assert slots.where(staff_id: office_regular, slot_type: :rest).exists?, "西園本部の人も休める"
    assert_no_double_booking

    forecast = RestForecast.new(Post.for_rotation.active_on(@day), Staff.attending_on(@day), WorkDay.for(@day).assignments, date: @day)
    assert_same forecast.for_post(@office), forecast.for_post(@west_posts.first), "見込みも西園と一緒"
    assert_not_same forecast.for_post(@office), forecast.for_post(@east_posts.first)
  end

  test "選んだローテーションと交代間隔が違う日は、その交代ありの配置の中だけで回し、知らせる" do
    @west.update!(slot_duration_minutes: 60)
    @office.update!(relief_rotation_group: @west)
    build!

    office_group = RotationGroup.find_by!(name: "西園本部")
    assert records.none? { |record| record["group_ids"].include?(office_group.id) }, "ほかの休憩回しは入らない"
    office_people = slots.where(rotation_group: office_group).distinct.pluck(:staff_id)
    assert_operator office_people.size, :>=, 2, "西園本部の中で交代する"
    slots.where(staff_id: office_people).each { |slot| assert_equal office_group.id, slot.rotation_group_id }
    warnings = SharedReliefScheduler.relief_choice_warnings(RotationGroup.where(name: %w[西園 東園 西園本部 東口]).to_a, @day)
    assert_equal 1, warnings.size
    assert_match "「西園本部」は「西園」ローテーションの休憩回しが入る配置場所にしていますが、交代間隔かコマの区切りの時刻が違うため", warnings.first
    assert_no_double_booking
  end

  test "選んだローテーションがその日動いていなければ、現場全体の休憩回しが入る" do
    @office.update!(relief_rotation_group: @west)
    @west_posts.each { |post| post.update!(base_post: false) }
    build!

    assert_equal [ group_ids("東園", "西園本部", "東口") ], records.map { |record| record["group_ids"].sort }
    groups = RotationGroup.where(name: %w[東園 西園本部 東口]).to_a
    assert_match "この日は「西園」の時間割が無いため、現場全体の休憩回しが入ります", SharedReliefScheduler.relief_choice_warnings(groups, @day).sole
  end

  test "「ローテーションごと・配置場所ごとに付ける」の現場でも、選んだローテーションとは休憩回しを共有し、選んでいない所はその中だけで回す" do
    Current.site.update!(shared_relief: false)
    @office.update!(relief_rotation_group: @west)
    build!

    assert_equal [ group_ids("西園", "西園本部") ], records.map { |record| record["group_ids"].sort }
    gate_group = RotationGroup.find_by!(name: "東口")
    gate_people = slots.where(rotation_group: gate_group).distinct.pluck(:staff_id)
    slots.where(staff_id: gate_people).each { |slot| assert_equal gate_group.id, slot.rotation_group_id, "東口は東口の中だけ" }
  end

  test "ほかの現場のローテーション・交代ありの配置ではない配置場所・ローテーションでない班は選べない" do
    other = RotationGroup.create!(name: "別の現場のローテーション", rotation_type: "multi_post", site: sites(:two),
                                  start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    @office.relief_rotation_group_id = other.id
    assert_not @office.valid?
    assert_includes @office.errors[:base], "休憩に入る休憩回しは、この現場のローテーションから選んでください"

    @office.relief_rotation_group_id = RotationGroup.for_post!(@gate).id
    assert_not @office.valid?, "交代ありの配置の班は選べない"

    choices = Post.relief_rotation_choices
    assert_equal [ "現場全体", nil ], choices.first, "先頭は「現場全体」"
    assert_includes choices, [ "西園ローテーション", @west.id ]
    assert_includes choices, [ "東園ローテーション", @east.id ]
    assert_not_includes choices.map(&:last), other.id, "ほかの現場のローテーションは出さない"

    @west_posts.first.update!(relief_rotation_group: @west)
    assert_nil @west_posts.first.reload.relief_rotation_group_id, "ローテーションの配置場所では使わない(空に戻す)"
    @office.update!(relief_rotation_group: @west)
    @office.update!(rotation_type: "fixed")
    assert_nil @office.reload.relief_rotation_group_id, "交代なしの配置に変えたら空に戻す"
  end

  test "選んだローテーションを消すと「現場全体」に戻る" do
    @office.update!(relief_rotation_group: @west)
    @west.destroy!

    assert_nil @office.reload.relief_rotation_group_id
    assert_equal "現場全体", @office.relief_label
  end
end
