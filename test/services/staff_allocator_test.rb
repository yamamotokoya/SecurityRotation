require "test_helper"

class StaffAllocatorTest < ActiveSupport::TestCase
  setup do
    @date = Date.new(2026, 10, 30)
    @post = Post.create!(name: "二人ポスト", required_count: 2, rotation_type: "single_post")
    @group = RotationGroup.create!(name: "割当検証", start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("09:00"), slot_duration_minutes: 30)
    # テストを軽くするため、目安を B 3日・A 15日にする
    sites(:one).update!(grade_b_days: 3, grade_a_days: 15)
    Current.site = sites(:one).reload
  end

  # 評価 A・B・C は出勤日数で自動。S・D は責任者が手で付ける
  DAYS = { "C" => 0, "B" => 3, "A" => 15 }.freeze

  def staff(name, grade = "C", type: "アルバイト")
    override = grade if %w[S D].include?(grade)
    Staff.create!(name:, staff_type: type, grade_override: override).tap do |s|
      DAYS.fetch(grade, 0).times { |n| s.work_histories.create!(work_date: @date - 1 - n) }
    end
  end

  def worked_at!(staff, post, date)
    @group.schedule_slots.create!(staff:, post:, work_date: date, slot_type: :duty,
      start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("08:30"))
  end

  def allocate(posts, staffs, policy: "standard")
    StaffAllocator.new(posts:, staffs:, policy:, date: @date).call
  end

  def reasons(result, post, staff) = result.notes.dig(post.id.to_s, "reasons", staff.id.to_s)
  def warnings(result, post) = result.notes.dig(post.id.to_s, "warnings") || []

  test "必要人数が空のまま残っている配置場所があっても止まらない" do
    blank = Post.create!(name: "空欄", rotation_type: "single_post")
    blank.update_column(:required_count, nil)

    assert_nothing_raised { allocate([ @post, blank ], [ staff("一") ]) }
  end

  test "重要な配置場所には、D(要注意人物)の人を入れない" do
    important = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", important: true)
    careful = staff("大川", "D")
    rookie = staff("佐藤")

    result = allocate([ important ], [ careful, rookie ])

    assert_equal [ rookie.id ], result.assignments[important.id.to_s]
    assert_equal [ careful.id ], result.unassigned.map(&:id)
    assert_equal [ "重要な配置場所に D の人は入れないため、C の佐藤さんを選択" ], reasons(result, important, rookie)
  end

  test "重要な配置場所に入れられる人が D の人しかいなければ、空けて警告を残す" do
    important = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", important: true)
    careful = staff("要注意さん", "D")

    result = allocate([ important ], [ careful ])

    assert_empty result.assignments[important.id.to_s]
    assert_includes warnings(result, important), "重要な配置場所に入れられる人が足りません（D の人は自動では入れません）"
  end

  test "D の人も、重要でない配置場所にはふつうに入る" do
    plain = Post.create!(name: "駐車場", required_count: 1, rotation_type: "single_post")
    careful = staff("要注意さん", "D")

    assert_equal [ careful.id ], allocate([ plain ], [ careful ]).assignments[plain.id.to_s]
  end

  test "A以上の必要人数を先に満たし、評価と条件で読める理由を残す" do
    @post.update!(min_a_count: 1)
    suzuki = staff("鈴木", "A")
    rookies = [ staff("新人A"), staff("新人B") ]

    result = allocate([ @post ], [ *rookies, suzuki ])

    assigned = result.assignments[@post.id.to_s]
    assert_equal suzuki.id, assigned.first, "A を先に入れる"
    assert_equal 2, assigned.size
    assert_equal "A以上が1人要る配置場所なので、A の鈴木さんを選択", reasons(result, @post, suzuki).first
  end

  test "A以上が足りなければ、入れられる人で埋めて警告を残す" do
    @post.update!(min_a_count: 2)
    result = allocate([ @post ], [ staff("エー", "A"), staff("ビー", "B") ])

    assert_equal 2, result.assignments[@post.id.to_s].size
    assert_includes warnings(result, @post), "A以上が足りません（必要 2人・今 1人）"
  end

  test "A以上が必要な配置場所を先に埋め、条件のない配置場所に A を先に使わない" do
    plain = Post.create!(name: "条件なし", required_count: 1, rotation_type: "single_post")
    needs = Post.create!(name: "A以上が必要", required_count: 1, rotation_type: "single_post", min_a_count: 1)
    skilled = staff("エー", "A")
    familiar = staff("ビー", "B")

    # 組ませる方針は1人目に評価の高い人を選ぶので、順番どおりだと条件なしの配置場所が A を取ってしまう
    result = allocate([ plain, needs ], [ skilled, familiar ], policy: "balanced_pair")

    assert_equal [ skilled.id ], result.assignments[needs.id.to_s]
    assert_equal [ familiar.id ], result.assignments[plain.id.to_s]
  end

  test "条件を満たしたあとは、S・A を温存して評価の低い人から入れる" do
    plain = Post.create!(name: "条件なし", required_count: 1, rotation_type: "single_post")
    skilled = staff("鈴木", "A")
    familiar = staff("田中", "B")

    result = allocate([ plain ], [ skilled, familiar ])

    assert_equal [ familiar.id ], result.assignments[plain.id.to_s]
    assert_equal "重要でない配置場所なので、評価の低い順に B の田中さんを選択（A以上はほかに残す）", reasons(result, plain, familiar).first
  end

  test "2人の配置場所を C(新人)だけで組ませない" do
    rookies = [ staff("新人1"), staff("新人2") ]
    familiar = staff("田中", "B")

    # 温存の方針だと、C の2人が選ばれるところ
    result = allocate([ @post ], [ *rookies, familiar ])

    assigned = result.assignments[@post.id.to_s]
    assert_includes assigned, familiar.id
    assert_equal "2人の配置場所が C・D だけにならないよう、B の田中さんを選択", reasons(result, @post, familiar).first
  end

  test "C しか残っていなければ、C だけで組んで警告を残す" do
    result = allocate([ @post ], [ staff("新人1"), staff("新人2") ])

    assert_equal 2, result.assignments[@post.id.to_s].size
    assert_includes warnings(result, @post), "B以上の人が残っていないため、C・D だけの組み合わせです"
  end

  test "2人の配置場所を、その配置場所が初めての人だけで組ませない" do
    @post.update!(important: true)
    first1 = staff("初めてのA1", "A")
    first2 = staff("初めてのA2", "A")
    veteran = staff("山本", "B")
    worked_at!(veteran, @post, @date - 3)

    # 重要な配置場所には評価の高い人から入れるので、ふつうなら初めての A 2人が選ばれるところ
    result = allocate([ @post ], [ first1, first2, veteran ])

    assigned = result.assignments[@post.id.to_s]
    assert_includes assigned, veteran.id
    assert_equal 2, assigned.size
    assert_equal "初めての人だけにならないよう、ここを1日経験した B の山本さんを選択", reasons(result, @post, veteran).first
  end

  test "経験者がいなければ、初めての人だけで組んで警告を残す" do
    result = allocate([ @post ], [ staff("初A", "B"), staff("初B", "B") ])

    assert_equal 2, result.assignments[@post.id.to_s].size
    assert_includes warnings(result, @post), "この配置場所の経験者がいないため、初めての人だけの組み合わせです"
  end

  test "同じ評価の中では、その配置場所の経験が多い人を先に選ぶ" do
    plain = Post.create!(name: "条件なし", required_count: 1, rotation_type: "single_post")
    newcomer = staff("ここは初めて", "B")
    regular = staff("ここの常連", "B")
    2.times { |n| worked_at!(regular, plain, @date - 1 - n) }

    assert_equal [ regular.id ], allocate([ plain ], [ newcomer, regular ]).assignments[plain.id.to_s]
  end

  test "選んだ人ごとに理由を記録し、NGペアは同じ配置場所に入れない" do
    a = staff("エー", "A")
    b = staff("ビー")
    c = staff("シー")
    NgPair.create!(staff: a, ng_staff: b)

    result = allocate([ @post ], [ a, b, c ], policy: "balanced_pair")

    assert_equal [ a.id, c.id ], result.assignments[@post.id.to_s]
    assert_equal [ b.id ], result.unassigned.map(&:id)
    assert_equal "C と組む軸として、評価の高い順に A のエーさんを選択", reasons(result, @post, a).first
    # NGペアで外したビーさんが、外さなければ入っていた(同じ C で登録が先)ので、それを決め手として書く
    assert_equal [ "エーさんと NGペアのビーさんを避け、C のシーさんを選択" ], reasons(result, @post, c)
  end

  test "必要な人数ぶんの有資格者を入れ、資格が必要な配置場所を先に埋める" do
    license = Qualification.create!(name: "施設警備2級")
    plain_post = Post.create!(name: "資格不要", required_count: 1, rotation_type: "single_post")
    @post.post_qualification_requirements.create!(qualification: license, required_count: 1)

    licensed = staff("有資格者")
    others = [ staff("無資格A", "B"), staff("無資格B", "B") ]
    licensed.qualifications << license

    # 温存の方針は評価の低い人から入れる。資格の無い配置場所が先に並んでいても、
    # 有資格者(C)が先に取られないこと
    result = allocate([ plain_post, @post ], [ licensed, *others ])

    assert_includes result.assignments[@post.id.to_s], licensed.id
    assert_not_includes result.assignments[plain_post.id.to_s], licensed.id
  end

  test "最後の枠で有資格者だけに絞り、理由を残す" do
    license = Qualification.create!(name: "交通誘導2級")
    @post.update!(important: true)
    @post.post_qualification_requirements.create!(qualification: license, required_count: 1)
    low = staff("佐藤")
    low.qualifications << license
    high1 = staff("エー1", "A")
    high2 = staff("エー2", "A")

    result = allocate([ @post ], [ high1, high2, low ])

    assigned = result.assignments[@post.id.to_s]
    assert_includes assigned, low.id
    assert_equal "この配置場所に必要な資格（交通誘導2級）を持つ C の佐藤さんを選択", reasons(result, @post, low).first
  end

  test "以前の方針の名前は、新しい方針に読み替える" do
    assert_equal "standard", StaffAllocator.normalize_policy("target_just")
    assert_equal "standard", StaffAllocator.normalize_policy("reserve_veteran")
    assert_equal "standard", StaffAllocator.normalize_policy("reserve_rookie")
    assert_equal "standard", StaffAllocator.normalize_policy("important_first")
    assert_equal "balanced_pair", StaffAllocator.normalize_policy("balanced_pair")
    assert_equal "standard", StaffAllocator.normalize_policy(nil)
    assert_equal "standard", StaffAllocator.normalize_policy("bogus")
  end

  test "重要な配置場所を含む班は、班の配置場所すべてに D の人を入れない(交代で重要な持ち場に立つため)" do
    gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "multi_post", rotation_group_code: "西園", important: true)
    lot = Post.create!(name: "駐車場", required_count: 1, rotation_type: "multi_post", rotation_group_code: "西園")
    careful = staff("大川", "D")
    others = [ staff("佐藤"), staff("田中") ]

    result = allocate([ gate, lot ], [ careful, *others ])

    assert_not_includes result.assignments.values.flatten, careful.id
    assert_equal [ careful ], result.unassigned
  end

  test "重要な配置場所を含む班に D の人しか残っていなければ、重要でない持ち場に入れて警告を残す" do
    gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "multi_post", rotation_group_code: "西園", important: true)
    lot = Post.create!(name: "駐車場", required_count: 1, rotation_type: "multi_post", rotation_group_code: "西園")
    careful = staff("大川", "D")
    plain = staff("佐藤")

    result = allocate([ gate, lot ], [ careful, plain ])

    assert_equal [ plain.id ], result.assignments[gate.id.to_s]
    assert_equal [ careful.id ], result.assignments[lot.id.to_s]
    assert_includes warnings(result, lot), "D の人しか残っていないため、重要な配置場所「正面ゲート」のあるローテーションに入れました"
  end

  test "重要な配置場所には、方針が温存でも S → A の順に置き、重要でない所は評価の低い人から入れる" do
    important = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", important: true)
    plain = Post.create!(name: "駐車場", required_count: 1, rotation_type: "single_post")
    skilled = staff("鈴木", "A")
    leader = staff("高橋", "S") # 出勤は少ないが、班のリーダーを任せられる
    rookie = staff("佐藤")

    result = allocate([ plain, important ], [ skilled, leader, rookie ])

    assert_equal [ leader.id ], result.assignments[important.id.to_s]
    assert_equal "重要な配置場所なので、評価の高い順に S の高橋さんを選択", reasons(result, important, leader).first
    assert_equal [ rookie.id ], result.assignments[plain.id.to_s]
    assert_equal "重要でない配置場所なので、経験を積めるよう C の佐藤さんを選択（A以上はほかに残す）", reasons(result, plain, rookie).first
  end

  test "重要な配置場所に C の人を入れるときは、重要を理由にせず、実際の理由を書く" do
    important = Post.create!(name: "西園本部", required_count: 2, rotation_type: "single_post", important: true)
    suzuki = staff("鈴木", "A")
    rookies = [ staff("田口"), staff("五味") ]
    careful = staff("大川", "D")

    result = allocate([ important ], [ suzuki, *rookies, careful ])

    assert_equal "重要な配置場所なので、評価の高い順に A の鈴木さんを選択", reasons(result, important, suzuki).first
    second = rookies.find { |s| result.assignments[important.id.to_s].include?(s.id) }
    assert_equal "B以上の人が残っていないため、C の#{second.name}さんを選択", reasons(result, important, second).first
    result.notes.dig(important.id.to_s, "reasons").each_value do |texts|
      assert_no_match(/重要な配置場所のため、C/, texts.first)
    end
  end

  test "重要な配置場所に S と A がいれば S を先に置く" do
    important = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", important: true)
    a = staff("エー", "A")
    leader = staff("山本", "S")

    result = allocate([ important ], [ a, leader ])

    assert_equal [ leader.id ], result.assignments[important.id.to_s]
    assert_equal "重要な配置場所なので、評価の高い順に S の山本さんを選択", reasons(result, important, leader).first
  end

  test "A以上と C を組ませる方針は、2人目に C の人を選ぶ" do
    a = staff("エー", "A")
    b = staff("ビー", "B")
    c = staff("シー")

    result = allocate([ @post ], [ b, c, a ], policy: "balanced_pair")

    assert_equal [ a.id, c.id ], result.assignments[@post.id.to_s]
  end

  test "重要な配置場所の残りの枠に A を使い切らず、あとの配置場所の「A以上◯人」に残す" do
    hq = Post.create!(name: "西園本部", required_count: 2, rotation_type: "single_post", important: true, min_a_count: 1)
    gate = Post.create!(name: "正門", required_count: 1, rotation_type: "single_post", important: true, min_a_count: 1)
    a1 = staff("山田", "A")
    a2 = staff("松田", "A")
    b = staff("鈴木", "B")

    result = allocate([ hq, gate ], [ a1, a2, b ])

    assert_equal [ a1.id, b.id ], result.assignments[hq.id.to_s]
    assert_equal [ a2.id ], result.assignments[gate.id.to_s]
    assert_equal "A以上を「正門」に残すため、B の鈴木さんを選択", reasons(result, hq, b).first
    assert_empty warnings(result, gate)
  end

  test "重要でない2人の配置場所を、C と D だけで組ませない(C を先に入れ、D は後)" do
    careful = staff("大川", "D")
    rookie = staff("佐藤")
    b = staff("鈴木", "B")

    result = allocate([ @post ], [ careful, rookie, b ])

    assert_equal [ rookie.id, b.id ], result.assignments[@post.id.to_s]
    assert_equal [ careful ], result.unassigned
    assert_equal "2人の配置場所が C・D だけにならないよう、B の鈴木さんを選択", reasons(result, @post, b).first
  end

  test "出勤が D の人だけの日は、重要でない配置場所に D どうしで入れて警告を残す" do
    result = allocate([ @post ], [ staff("大川", "D"), staff("小川", "D") ])

    assert_equal 2, result.assignments[@post.id.to_s].size
    assert_includes warnings(result, @post), "B以上の人が残っていないため、C・D だけの組み合わせです"
  end

  test "A以上と C を組ませる方針でも、重要な配置場所には S → A → B → C の順に置く" do
    @post.update!(important: true)
    a = staff("エー", "A")
    b = staff("ビー", "B")
    c = staff("シー")

    result = allocate([ @post ], [ c, b, a ], policy: "balanced_pair")

    assert_equal [ a.id, b.id ], result.assignments[@post.id.to_s]
    assert_equal [ c ], result.unassigned
  end

  # ---- 理由の文: その人に決まった本当の決め手を書く ----

  test "重要でない配置場所に C の人を入れるときは、経験を積めるようにと書き、「条件を満たしているため」とは書かない" do
    plain = Post.create!(name: "駐車場", required_count: 1, rotation_type: "single_post")
    rookies = [ staff("佐藤"), staff("田中") ]

    result = allocate([ plain ], rookies)

    assert_equal [ "重要でない配置場所なので、経験を積めるよう C の佐藤さんを選択" ], reasons(result, plain, rookies.first)
  end

  test "重要でない配置場所に D の人を入れるときは、B以上をほかに残すと書く" do
    plain = Post.create!(name: "駐車場", required_count: 1, rotation_type: "single_post")
    careful = staff("大川", "D")
    b = staff("鈴木", "B")

    result = allocate([ plain ], [ careful, b ])

    assert_equal [ "重要でない配置場所なので、D の大川さんを選択（B以上はほかに残す）" ], reasons(result, plain, careful)
  end

  test "重要な配置場所を含む班の、重要でない持ち場には、班で回る重要な配置場所の名前を書く" do
    gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "multi_post", rotation_group_code: "西園", important: true)
    lot = Post.create!(name: "駐車場", required_count: 1, rotation_type: "multi_post", rotation_group_code: "西園")
    a1 = staff("山田", "A")
    a2 = staff("松田", "A")

    result = allocate([ gate, lot ], [ a1, a2, staff("佐藤") ])

    assert_equal "重要な配置場所なので、評価の高い順に A の山田さんを選択", reasons(result, gate, a1).first
    assert_equal "ローテーションで重要な「正面ゲート」も回るので、評価の高い順に A の松田さんを選択", reasons(result, lot, a2).first
  end

  test "同じ評価の人の中で、その配置場所の経験の多さで決めたときは、経験日数を書き添える" do
    plain = Post.create!(name: "駐車場", required_count: 1, rotation_type: "single_post")
    newcomer = staff("ここは初めて", "B")
    regular = staff("ここの常連", "B")
    2.times { |n| worked_at!(regular, plain, @date - 1 - n) }

    result = allocate([ plain ], [ newcomer, regular ])

    assert_equal [ "重要でない配置場所なので、評価の低い順に B のここの常連さんを選択", "同じ B の中で、ここの経験が多い（2日）" ],
                 reasons(result, plain, regular)
  end

  test "A以上と C を組ませる方針では、組む相手の名前を書く" do
    a = staff("エー", "A")
    b = staff("ビー", "B")
    c = staff("シー")

    result = allocate([ @post ], [ a, b, c ], policy: "balanced_pair")

    assert_equal "C と組む軸として、評価の高い順に A のエーさんを選択", reasons(result, @post, a).first
    assert_equal "A のエーさんと組ませるため、C のシーさんを選択", reasons(result, @post, c).first
  end

  test "組ませる方針で C の人が残っていなければ、そう書く" do
    a = staff("エー", "A")
    b = staff("ビー", "B")

    result = allocate([ @post ], [ a, b ], policy: "balanced_pair")

    assert_equal "ほかに入れる人がいないため、B のビーさんを選択", reasons(result, @post, b).first
    result = allocate([ @post ], [ a, b, staff("ビー2", "B") ], policy: "balanced_pair")
    assert_equal "C の人が残っていないため、組の相手に B のビーさんを選択", reasons(result, @post, b).first
  end

  test "NGペアがあっても選ぶ人が変わらなければ、NGペアのことは書かない" do
    a = staff("エー", "A")
    c1 = staff("シー1")
    c2 = staff("シー2")
    c3 = staff("シー3")
    NgPair.create!(staff: a, ng_staff: c2)

    result = allocate([ @post ], [ a, c1, c2, c3 ], policy: "balanced_pair")

    assert_equal [ "A のエーさんと組ませるため、C のシー1さんを選択" ], reasons(result, @post, c1)
  end

  test "理由の1行目は、どの場面でも「〜を選択」で終わる短い文で、言い切りの言葉を使わない" do
    license = Qualification.create!(name: "普通救命講習")
    gate = Post.create!(name: "正面ゲート", required_count: 2, rotation_type: "single_post", important: true, min_a_count: 1)
    aid = Post.create!(name: "救護所", required_count: 1, rotation_type: "single_post")
    aid.post_qualification_requirements.create!(qualification: license, required_count: 1)
    lot = Post.create!(name: "駐車場", required_count: 2, rotation_type: "single_post")
    people = [ staff("山本", "S"), staff("鈴木", "A"), staff("田中", "B"), staff("佐藤"), staff("高橋"), staff("大川", "D"), staff("小川", "B") ]
    people[3].qualifications << license
    NgPair.create!(staff: people[3], ng_staff: people[4])

    %w[standard balanced_pair].each do |policy|
      result = allocate([ gate, aid, lot ], people, policy:)
      firsts = result.notes.values.flat_map { |n| n["reasons"].values.map(&:first) }
      assert_equal result.assignments.values.flatten.size, firsts.size
      firsts.each do |text|
        assert_match(/を選択（[^）]+）\z|を選択\z/, text)
        assert_operator text.size, :<=, 50, text
        assert_no_match(/条件を満たしているため|最適|必ず|公平/, text)
      end
    end
  end

  # ---- 同じ入力なら、同じ人が同じ所に入り、同じ理由になる ----

  test "同じ配置場所・同じ出勤・同じ方針なら、渡す順が変わっても同じ割り当て・同じ理由になる" do
    license = Qualification.create!(name: "普通救命講習")
    gate = Post.create!(name: "正面ゲート", required_count: 2, rotation_type: "multi_post", rotation_group_code: "西園", important: true)
    lot = Post.create!(name: "駐車場", required_count: 1, rotation_type: "multi_post", rotation_group_code: "西園")
    aid = Post.create!(name: "救護所", required_count: 1, rotation_type: "single_post")
    aid.post_qualification_requirements.create!(qualification: license, required_count: 1)
    hall = Post.create!(name: "ホール", required_count: 2, rotation_type: "single_post", min_a_count: 1)
    plain = Post.create!(name: "通用口", required_count: 1, rotation_type: "single_post")
    posts = [ gate, lot, aid, hall, plain ]
    people = [ staff("山本", "S"), staff("鈴木", "A"), staff("松田", "A"), staff("田中", "B"), staff("小川", "B"),
               staff("佐藤"), staff("高橋"), staff("中村"), staff("大川", "D") ]
    [ people[5], people[7] ].each { |s| s.qualifications << license }
    NgPair.create!(staff: people[1], ng_staff: people[3])
    worked_at!(people[6], plain, @date - 2)

    %w[standard balanced_pair].each do |policy|
      first = allocate(posts, people, policy:)
      5.times do |n|
        again = allocate(posts.shuffle(random: Random.new(n)), people.shuffle(random: Random.new(n + 10)), policy:)
        assert_equal first.assignments, again.assignments, "#{policy}: 割り当てが同じ"
        assert_equal first.notes, again.notes, "#{policy}: 理由・警告が同じ"
        assert_equal first.unassigned.map(&:id), again.unassigned.map(&:id), "#{policy}: 待機の人と並びが同じ"
      end
    end
  end

  test "NGペアが決め手のときも、2行目以降(同じ評価の中での経験日数など)は消さない" do
    a = staff("エー", "A")
    b = staff("ビー")
    c2 = staff("シー2")
    c3 = staff("シー3")
    3.times { |n| worked_at!(b, @post, @date - 1 - n) }
    2.times { |n| worked_at!(c2, @post, @date - 1 - n) }
    worked_at!(a, @post, @date - 1) # 「初めての人だけにしない」で絞られないように
    NgPair.create!(staff: a, ng_staff: b)

    result = allocate([ @post ], [ a, b, c2, c3 ], policy: "balanced_pair")

    assert_equal [ "エーさんと NGペアのビーさんを避け、C のシー2さんを選択", "同じ C の中で、ここの経験が多い（2日）" ],
                 reasons(result, @post, c2)
  end

  test "組ませる方針で1人目が A以上でなくても、A以上がまだ残っていれば「A以上が残っていない」とは書かない" do
    four = Post.create!(name: "四人ポスト", required_count: 4, rotation_type: "single_post")
    a1 = staff("エー1", "A")
    a2 = staff("エー2", "A")
    b = staff("ビー", "B")
    c1 = staff("シー1")
    c2 = staff("シー2")
    c3 = staff("シー3")
    NgPair.create!(staff: a1, ng_staff: a2)

    result = allocate([ four ], [ a1, a2, b, c1, c2, c3 ], policy: "balanced_pair")

    assert_equal [ a1.id, c1.id, b.id, c2.id ], result.assignments[four.id.to_s]
    assert_equal "エー1さんと NGペアのエー2さんを避け、B のビーさんを選択", reasons(result, four, b).first
    assert_equal "組ませる方針なので、B のビーさんの相手に C のシー2さんを選択", reasons(result, four, c2).first
  end

  test "組ませる方針で A以上が本当に残っていなければ、そう書く" do
    b = staff("ビー", "B")
    c = staff("シー")

    result = allocate([ @post ], [ b, c, staff("シー2") ], policy: "balanced_pair")

    assert_equal "A以上が残っていないため、B のビーさんと組む C のシーさんを選択", reasons(result, @post, c).first
  end
end
