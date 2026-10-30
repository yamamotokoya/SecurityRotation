require "test_helper"

class StaffAllocatorTest < ActiveSupport::TestCase
  setup do
    @date = Date.new(2026, 10, 30)
    @post = Post.create!(name: "二人ポスト", required_count: 2, rotation_type: "single_post", min_score: 0)
    @group = RotationGroup.create!(name: "割当検証", start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("09:00"), slot_duration_minutes: 30)
  end

  def staff(name, type: "アルバイト")
    Staff.create!(name:, staff_type: type)
  end

  def worked_at!(staff, post, date)
    @group.schedule_slots.create!(staff:, post:, work_date: date, slot_type: :duty,
      start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("08:30"))
  end

  test "2人のポストを、そのポストが初めての人だけで組ませない" do
    rookie1 = staff("初めて1")
    rookie2 = staff("初めて2")
    veteran = staff("経験者")
    worked_at!(veteran, @post, @date - 3)

    # ベテラン温存(スコアの低い順)だと、初めての2人が選ばれるところ
    result = StaffAllocator.new(posts: [ @post ], staffs: [ rookie1, rookie2, veteran ],
      policy: "reserve_veteran", date: @date).call

    assigned = result.assignments[@post.id.to_s]
    assert_includes assigned, veteran.id
    assert_equal 2, assigned.size
    assert_includes result.notes.dig(@post.id.to_s, "reasons", veteran.id.to_s),
      "初めての人だけにならないよう経験者を選択"
  end

  test "経験者がいなければ、初めての人だけで組んで警告を残す" do
    staffs = [ staff("初A"), staff("初B") ]
    result = StaffAllocator.new(posts: [ @post ], staffs:, policy: "reserve_veteran", date: @date).call

    assert_equal 2, result.assignments[@post.id.to_s].size
    assert_includes result.notes.dig(@post.id.to_s, "warnings"),
      "このポストの経験者がいないため、初めての人だけの組み合わせです"
  end

  test "選んだ人ごとに理由を記録し、NGペアは同じポストに入れない" do
    a = staff("エー", type: "社員")
    b = staff("ビー")
    c = staff("シー")
    NgPair.create!(staff: a, ng_staff: b)

    result = StaffAllocator.new(posts: [ @post ], staffs: [ a, b, c ], policy: "balanced_pair", date: @date).call

    assigned = result.assignments[@post.id.to_s]
    assert_equal [ a.id, c.id ], assigned
    assert_equal [ b.id ], result.unassigned.map(&:id)
    reasons = result.notes.dig(@post.id.to_s, "reasons")
    assert_equal "ペアの軸として、スコアの高い人を選択", reasons[a.id.to_s].first
    assert_includes reasons[c.id.to_s], "NGペアを避けて選択"
  end
end
