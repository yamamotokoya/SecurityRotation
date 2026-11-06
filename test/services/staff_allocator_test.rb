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

  test "必要人数が空のまま残っている配置場所があっても止まらない" do
    blank = Post.create!(name: "空欄", rotation_type: "single_post")
    blank.update_column(:required_count, nil)

    assert_nothing_raised do
      StaffAllocator.new(posts: [ @post, blank ], staffs: [ staff("一") ], policy: "target_just", date: @date).call
    end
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
      "この配置場所の経験者がいないため、初めての人だけの組み合わせです"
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

  test "必要な人数ぶんの有資格者を入れ、資格が必要なポストを先に埋める" do
    license = Qualification.create!(name: "施設警備2級")
    plain_post = Post.create!(name: "資格不要", required_count: 1, rotation_type: "single_post", min_score: 0)
    @post.post_qualification_requirements.create!(qualification: license, required_count: 1)

    licensed = staff("有資格者", type: "社員")
    others = [ staff("無資格A"), staff("無資格B") ]
    licensed.qualifications << license

    # スコアの高い人から入れる方針。資格の無いポストが先に並んでいても、
    # 有資格者(社員=高スコア)が先に取られないこと
    result = StaffAllocator.new(posts: [ plain_post, @post ], staffs: [ licensed, *others ],
      policy: "reserve_rookie", date: @date).call

    assert_includes result.assignments[@post.id.to_s], licensed.id
    assert_not_includes result.assignments[plain_post.id.to_s], licensed.id
  end

  test "最後の枠で有資格者だけに絞り、理由を残す" do
    license = Qualification.create!(name: "交通誘導2級")
    @post.post_qualification_requirements.create!(qualification: license, required_count: 1)
    low = staff("低スコア有資格")
    low.qualifications << license
    high1 = staff("高スコア1", type: "社員")
    high2 = staff("高スコア2", type: "社員")

    result = StaffAllocator.new(posts: [ @post ], staffs: [ high1, high2, low ],
      policy: "reserve_rookie", date: @date).call

    assigned = result.assignments[@post.id.to_s]
    assert_includes assigned, low.id
    assert_includes result.notes.dig(@post.id.to_s, "reasons", low.id.to_s), "資格者（交通誘導2級）が必要なため選択"
  end
end
