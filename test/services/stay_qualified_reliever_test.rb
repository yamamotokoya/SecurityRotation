require "test_helper"

# 「配置場所は固定」の班に資格が要る配置場所があるとき、自動配置でその資格者を休憩回し(待機)に残す
class StayQualifiedRelieverTest < ActiveSupport::TestCase
  setup do
    @date = Date.current
    @staffs = []
    @license = Qualification.create!(name: "検証の資格")
  end

  def group(code, names, style: :stay, minutes: 30)
    posts = names.map do |name|
      Post.create!(name:, rotation_type: "multi_post", rotation_group_code: code, required_count: 1)
        .tap { |post| post.post_activations.create!(active_date: @date) }
    end
    RotationGroup.create!(name: code, rotation_type: "multi_post", rotation_style: style, start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("12:00"), slot_duration_minutes: minutes)
    posts
  end

  def needs(post, qualification = @license) = post.post_qualification_requirements.create!(qualification:, required_count: 1)

  # grade: 評価(新人は C)。qualifications: 持っている資格
  def staff(name, grade: nil, qualifications: [])
    Staff.create!(name:, grade_override: grade).tap do |s|
      s.work_histories.create!(work_date: @date)
      qualifications.each { |q| s.staff_qualifications.create!(qualification: q) }
      @staffs << s
    end
  end

  def allocate(posts) = StaffAllocator.new(posts:, staffs: @staffs, date: @date).call

  def qualified?(s, qualification = @license) = s.staff_qualifications.exists?(qualification:)

  test "資格者が持ち場に入りそうでも入れ替えて、休憩回し(待機)に資格者を1人残す" do
    posts = group("固定班", %w[D E F])
    needs(posts.first)
    q1 = staff("資格1", qualifications: [ @license ])
    q2 = staff("資格2", qualifications: [ @license ])
    staff("一般1", grade: "B")
    staff("一般2", grade: "B")

    result = allocate(posts)

    assert_equal 1, result.unassigned.size
    assert qualified?(result.unassigned.first), "待機に資格者が残る"
    assert result.assignments[posts.first.id.to_s].any? { |id| [ q1.id, q2.id ].include?(id) }, "D には資格者が入る(持ち場が先)"
    reasons = result.notes.values.flat_map { |n| n["reasons"].values.flatten }
    # 理由には、待機に残した資格者の名前と、代わりに入れた人を書く
    assert(reasons.any? { |r| r.match?(/\A資格（検証の資格）のある資格[12]さんを休憩回しに残し、代わりに B の一般[12]さんを選択\z/) }, reasons.inspect)
  end

  test "資格者が1人しかいなければ持ち場を優先し、時間割では知らせが出る" do
    posts = group("固定班", %w[D E F])
    needs(posts.first)
    only = staff("資格1", qualifications: [ @license ])
    3.times { |i| staff("一般#{i + 1}") }

    result = allocate(posts)

    assert_equal [ only.id ], result.assignments[posts.first.id.to_s]
    assert_not qualified?(result.unassigned.first)
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
    group = RotationGroup.find_by!(name: "固定班")
    assert(SharedReliefScheduler.stay_warnings([ group ], @date).any? { |w| w.include?("休憩回しの人に資格者がいない") })
  end

  test "資格が2種類あれば、それぞれの資格者を休憩回しに残す(両方持つ人がいれば1人で足りる)" do
    other = Qualification.create!(name: "検証の資格2")
    posts = group("固定班", %w[D E F])
    needs(posts.first)
    needs(posts.second, other)
    staff("資格1", qualifications: [ @license ])
    staff("資格1b", qualifications: [ @license ])
    staff("資格2", qualifications: [ other ])
    staff("資格2b", qualifications: [ other ])
    staff("一般1", grade: "B")

    result = allocate(posts)

    assert_equal 2, result.unassigned.size
    assert(result.unassigned.any? { |s| qualified?(s) }, "資格1の資格者が残る")
    assert(result.unassigned.any? { |s| qualified?(s, other) }, "資格2の資格者が残る")
  end

  test "まとまりが分かれていれば、まとまりごとに資格者を休憩回しに残し、時間割でもそれぞれのまとまりに入る" do
    def_posts = group("固定班", %w[D E F])
    gh_posts = group("固定班2", %w[G H], minutes: 60) # 刻みが違うので別のまとまり
    needs(def_posts.first)
    needs(gh_posts.first)
    4.times { |i| staff("資格#{i + 1}", qualifications: [ @license ]) }
    3.times { |i| staff("一般#{i + 1}", grade: "B") }

    result = allocate(def_posts + gh_posts)

    assert_equal 2, result.unassigned.size
    assert(result.unassigned.all? { |s| qualified?(s) }, "待機の2人とも資格者")
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
    [ "固定班", "固定班2" ].each do |name|
      record = SharedReliefScheduler.stay_record_for(RotationGroup.find_by!(name:), @date)
      assert(Staff.where(id: record["reliever_ids"]).any? { |s| qualified?(s) }, "#{name}の休憩回しに資格者がいる")
    end
    groups = RotationGroup.where(name: %w[固定班 固定班2]).to_a
    assert_empty SharedReliefScheduler.stay_warnings(groups, @date).select { |w| w.include?("資格") }, "資格者がいないという知らせは出ない"
  end

  test "資格者を残すと、資格の要る持ち場の人も休憩に入れる" do
    posts = group("固定班", %w[D E F])
    needs(posts.first)
    staff("資格1", qualifications: [ @license ])
    staff("資格2", qualifications: [ @license ])
    staff("一般1", grade: "B")
    staff("一般2", grade: "B")

    result = allocate(posts)
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)

    keeper = Staff.find(result.assignments[posts.first.id.to_s].first)
    assert ScheduleSlot.where(work_date: @date, staff: keeper, slot_type: :rest).exists?, "D の人にも休憩が入る"
    ScheduleSlot.where(work_date: @date, post: posts.first, slot_type: :duty).each do |slot|
      assert qualified?(slot.staff), "#{slot.start_time.strftime('%H:%M')} の D には資格者が入る"
    end
  end

  test "「複数の配置場所を回る」班では、資格者を待機に残すための入れ替えはしない" do
    posts = group("回る班", %w[A B C], style: :rotate)
    needs(posts.first)
    staff("資格1", qualifications: [ @license ])
    staff("資格2", qualifications: [ @license ])
    staff("一般1", grade: "B")
    staff("一般2", grade: "B")

    result = allocate(posts)

    reasons = result.notes.values.flat_map { |n| n["reasons"].values.flatten }
    assert(reasons.none? { |r| r.include?("休憩回しに残し") }, reasons.inspect)
  end

  test "入れ替えると2人の配置場所が C・D だけの組になるときは入れ替えない" do
    posts = group("固定班", %w[D E F])
    posts.first.update!(required_count: 2)
    holder = staff("資格B", grade: "B", qualifications: [ @license ])
    partner = staff("相方C")
    newcomer = staff("待機C")
    allocator = StaffAllocator.new(posts:, staffs: @staffs, date: @date)

    assert_not allocator.send(:can_replace?, posts.first, [ partner ], holder, newcomer), "C と C の組にはしない"
    assert allocator.send(:can_replace?, posts.first, [ holder ], partner, newcomer), "B が残るなら入れ替えてよい"
  end
end
