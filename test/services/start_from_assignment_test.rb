require "test_helper"

# 時間割の最初のコマは、配置の画面の配置(WorkDay#assignments)どおりに始める(RotationScheduleGenerator の先頭の
# 「配置どおりに始める」。作り手の声 2026-11-27: 配置を組み直して時間割を作り直したら、組み直した配置で作ってほしい)
class StartFromAssignmentTest < ActiveSupport::TestCase
  setup do
    @date = Date.current
    Current.work_date = @date
  end

  def active_post(name, code: nil, type: "multi_post")
    Post.create!(name:, required_count: 1, rotation_type: type, rotation_group_code: code).tap { |p| p.post_activations.create!(active_date: @date) }
  end

  def staff(name) = Staff.create!(name:).tap { |s| s.work_histories.create!(work_date: @date) }

  def first_slot(person) = ScheduleSlot.where(work_date: @date, staff: person).min_by(&:start_minute)

  # 配置の画面で名札を動かしたあとの形を保存して、［この配置で時間割を作る］と同じく作り直す
  def regenerate!(assignments)
    WorkDay.for(@date).update!(assignments: assignments.transform_keys { |post| post.id.to_s }.transform_values { |people| people.map(&:id) })
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: WorkDay.for(@date).assignments)
  end

  def assert_starts(expected)
    expected.each do |post, person|
      slot = first_slot(person)
      assert slot.duty?, "#{person.name}さんは最初のコマで配置につく"
      assert_equal post.name, slot.post.name, "#{person.name}さんは最初のコマで配置どおりの配置場所"
    end
  end

  def assert_no_double_booking
    double = ScheduleSlot.where(work_date: @date).group_by { |slot| [ slot.staff_id, slot.start_minute ] }.select { |_, list| list.size > 1 }
    assert_empty double
  end

  test "同じローテーションの中で名札を入れ替えて作り直すと、最初のコマが入れ替えたとおりになる" do
    Site.update_all(shared_relief: false)
    RotationGroup.create!(name: "正面", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("12:00"), slot_duration_minutes: 60)
    gate, desk, door = active_post("正門", code: "正面"), active_post("受付", code: "正面"), active_post("通用口", code: "正面")
    ito, suzuki, takahashi, kato = %w[伊藤 鈴木 高橋 加藤].map { |name| staff(name) }

    regenerate!(gate => [ ito ], desk => [ suzuki ], door => [ takahashi ])
    assert_starts(gate => ito, desk => suzuki, door => takahashi)
    assert first_slot(kato).rest?, "配置に無い人(待機)は、休憩から"

    regenerate!(gate => [ suzuki ], desk => [ takahashi ], door => [ ito ])
    assert_starts(gate => suzuki, desk => takahashi, door => ito)
    # そこからローテーション順(正門 → 受付 → 通用口 → 休憩)に回る
    second = ScheduleSlot.where(work_date: @date, staff: suzuki).sort_by(&:start_minute).second
    assert_equal "受付", second.post&.name
    assert_no_double_booking
  end

  test "交代なしの配置・交代ありの配置も、配置どおりに始める" do
    Site.update_all(shared_relief: false)
    monitor = active_post("モニター室", type: "fixed")
    lot = active_post("駐車場", type: "single_post")
    a, b, c = %w[一 二 三].map { |name| staff("配置#{name}") }

    regenerate!(monitor => [ b ], lot => [ c, a ].first(1))
    assert_starts(monitor => b, lot => c)
  end

  test "休憩回しを共有する日も、持ち場の人は最初のコマで配置どおりの配置場所に入る" do
    Site.update_all(shared_relief: true)
    RotationGroup.create!(name: "正面", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("12:00"), slot_duration_minutes: 30)
    gate, desk = active_post("正門", code: "正面"), active_post("受付", code: "正面")
    lot = active_post("駐車場", type: "single_post")
    ito, suzuki, takahashi = %w[伊藤 鈴木 高橋].map { |name| staff(name) }
    2.times { |i| staff("回し#{i + 1}") }

    # 共有する日は、最初のコマにだれが休むかは休憩をそろえる決まりで決まる(持ち場の人が最初のコマで休むこともある)。
    # そのときは休憩回しの人が、その人の配置場所に入る。持ち場の人が働くコマは、配置どおりの配置場所から回り始める
    regenerate!(gate => [ ito ], desk => [ suzuki ], lot => [ takahashi ])
    assert SharedReliefScheduler.shared_on?(RotationGroup.find_by!(name: "正面"), @date), "前提: 休憩回しを共有している"
    assert_home_start(gate => ito, desk => suzuki, lot => takahashi)

    regenerate!(gate => [ suzuki ], desk => [ ito ], lot => [ takahashi ])
    assert_home_start(gate => suzuki, desk => ito, lot => takahashi)
    assert_no_double_booking
  end

  # 最初のコマで、持ち場の人はその配置場所に入るか、休んでいる(休んでいれば、その配置場所にはほかの人が入る)
  def assert_home_start(expected)
    first_minute = ScheduleSlot.where(work_date: @date).map(&:start_minute).min
    expected.each do |post, person|
      slot = ScheduleSlot.where(work_date: @date, staff: person).find { |s| s.start_minute == first_minute }
      if slot.duty?
        assert_equal post.name, slot.post.name, "#{person.name}さんは最初のコマで配置どおりの配置場所"
      else
        assert ScheduleSlot.where(work_date: @date, post:).any? { |s| s.start_minute == first_minute && s.duty? }, "#{post.name}はだれかが入る"
      end
    end
  end
end
