require "test_helper"

class RotationScheduleGeneratorTest < ActiveSupport::TestCase
  test "call_grouped_by_code only assigns staffs attending today" do
    # フィクスチャの配置場所が同じ出勤者プールを取り合ってしまい検証しづらいため、
    # このテストでは配置場所を1つだけの状態にして検証する
    # (RotationGroupを先に消すとdependent: :destroyでjoinテーブルも片付く)
    RotationGroup.destroy_all
    Post.destroy_all
    my_post = Post.create!(name: "テスト配置場所", required_count: 1, rotation_type: "single_post")
    my_post.post_activations.create!(active_date: Date.current)

    attending = staffs(:one)
    attending.work_histories.find_or_create_by!(work_date: Date.current)

    not_attending = staffs(:two)
    not_attending.work_histories.where(work_date: Date.current).destroy_all

    results = RotationScheduleGenerator.call_grouped_by_code(assignments: nil)

    my_result = results.find { |r| r[:group].posts.include?(my_post) }
    assert my_result, "作成したポストに対応する時間割グループが見つかること"
    assert my_result[:success]

    assigned_staff_ids = my_result[:group].schedule_slots.pluck(:staff_id).uniq

    assert_includes assigned_staff_ids, attending.id
    assert_not_includes assigned_staff_ids, not_attending.id
  end

  test "call_grouped_by_code returns an empty array when nobody is attending today" do
    WorkHistory.where(work_date: Date.current).destroy_all

    assert_equal [], RotationScheduleGenerator.call_grouped_by_code(assignments: nil)
  end

  test "moving a post from single_post to a cycling group clears the old group's stale schedule" do
    RotationGroup.destroy_all
    Post.destroy_all
    post = Post.create!(name: "検証ゲート", required_count: 1, rotation_type: "single_post")
    post.post_activations.create!(active_date: Date.current)

    staff1 = staffs(:one)
    staff1.work_histories.find_or_create_by!(work_date: Date.current)
    staff2 = staffs(:two)
    staff2.work_histories.find_or_create_by!(work_date: Date.current)

    RotationScheduleGenerator.call_grouped_by_code(assignments: nil)
    old_group = RotationGroup.find_by!(name: "検証ゲート")
    old_group_id = old_group.id
    assert old_group.schedule_slots.exists?, "変更前は時間割が作られていること"

    # 交代ありの配置 → 循環グループへ変更
    post.update!(rotation_type: "multi_post", rotation_group_code: "GATE_GROUP_A")
    RotationScheduleGenerator.call_grouped_by_code(assignments: nil)

    new_group = RotationGroup.find_by!(name: "GATE_GROUP_A")

    # 空になった古いグループは、単独でまた時間割を作れると誤解させないよう
    # グループ一覧・時間割画面のどちらからも消えている(＝レコードごと削除)こと
    assert_not RotationGroup.exists?(old_group_id), "空になった古いグループが削除されていること"
    assert_includes new_group.posts, post
    assert new_group.schedule_slots.exists?, "新しいグループにだけ時間割が作られていること"
  end

  test "moving one post out of a multi-post cycling group only clears that post's slots" do
    RotationGroup.destroy_all
    Post.destroy_all
    post_a = Post.create!(name: "検証A門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "GROUP_X")
    post_b = Post.create!(name: "検証B門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "GROUP_X")
    [ post_a, post_b ].each { |p| p.post_activations.create!(active_date: Date.current) }

    staffs(:one).work_histories.find_or_create_by!(work_date: Date.current)
    staffs(:two).work_histories.find_or_create_by!(work_date: Date.current)

    RotationScheduleGenerator.call_grouped_by_code(assignments: nil)
    group_x = RotationGroup.find_by!(name: "GROUP_X")

    post_b.update!(rotation_group_code: "GROUP_Y")
    RotationScheduleGenerator.call_grouped_by_code(assignments: nil)

    group_x.reload
    group_y = RotationGroup.find_by!(name: "GROUP_Y")

    assert_equal [ post_a ], group_x.posts.to_a
    assert_not group_x.schedule_slots.where(post_id: post_b.id).exists?, "移動したポストの古いコマが残っていないこと"
    assert_includes group_y.posts, post_b
  end

  test "regenerating a single group does not drop a staff whose id happens to appear in an unrelated post's stale assignments" do
    # 「未配属の出勤メンバー」をドラッグ&ドロップでグループへ追加する add_staff や、
    # 交代時間設定の変更で単一グループだけを再生成する経路は、配置の画面の
    # session[:assignments](全ポスト分の生データ)をそのままRotationScheduleGenerator
    # に渡している。このグループとは無関係な他ポストへの(古い/別グループの)割当てに
    # たまたま追加したスタッフのIDが載っているだけで、このグループの担当ポストの
    # 割当てにも補充プールにも入れず、スタッフが1コマも割り当てられないまま
    # 脱落してしまう不具合があった。
    RotationGroup.destroy_all
    Post.destroy_all

    post = Post.create!(name: "検証門", required_count: 1, rotation_type: "single_post")
    unrelated_post = Post.create!(name: "無関係な別の門", required_count: 1, rotation_type: "single_post")

    original_member = staffs(:one)
    original_member.work_histories.find_or_create_by!(work_date: Date.current)

    newly_added = staffs(:two)
    newly_added.work_histories.find_or_create_by!(work_date: Date.current)

    group = RotationGroup.create!(
      name: "検証門",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "single_post"
    )
    group.post_ids = [ post.id ]
    group.staff_ids = [ original_member.id ]

    # add_staffアクションと同じ手順: グループへ追加してから、無関係な他ポストへの
    # 割当てとしてこのスタッフが載っている(古い)session[:assignments]付きで再生成
    group.staff_ids |= [ newly_added.id ]
    stale_assignments = { unrelated_post.id.to_s => [ newly_added.id ] }

    RotationScheduleGenerator.new(group, assignments: stale_assignments).call

    assigned_staff_ids = group.schedule_slots.pluck(:staff_id).uniq
    assert_includes assigned_staff_ids, newly_added.id, "追加したスタッフの名前が消えずに時間割へ反映されること"
    assert_includes assigned_staff_ids, original_member.id
  end

  test "a custom rotation_sequence with a rest marker is followed in the configured order over time" do
    RotationGroup.destroy_all
    Post.destroy_all
    Staff.where.not(id: [ staffs(:one).id, staffs(:two).id ]).destroy_all

    post_a = Post.create!(name: "検証A門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "SEQ_TEST")
    post_b = Post.create!(name: "検証B門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "SEQ_TEST")

    # 評価を明示的に分けて、並び順（評価が高い順）を確定させる
    top_staff  = Staff.create!(name: "検証太郎", staff_type: "社員", grade_override: "S")
    mid_staff  = Staff.create!(name: "検証次郎", staff_type: "社員", grade_override: "A")
    low_staff  = Staff.create!(name: "検証三郎", staff_type: "社員", grade_override: "B")
    [ top_staff, mid_staff, low_staff ].each { |s| s.work_histories.find_or_create_by!(work_date: Date.current) }

    group = RotationGroup.create!(
      name: "SEQ_TEST",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("09:30"), # 30分交代で3コマぶん
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    group.post_ids = [ post_a.id, post_b.id ]
    group.staff_ids = [ top_staff.id, mid_staff.id, low_staff.id ]

    # 「ポストA → 休憩 → ポストB」の順で回るよう明示的に設定
    group.sequence_items = [
      { "type" => "post", "post_id" => post_a.id },
      { "type" => "rest" },
      { "type" => "post", "post_id" => post_b.id }
    ]
    group.save!

    assert RotationScheduleGenerator.new(group).call

    top_staff_slots = group.schedule_slots.where(staff_id: top_staff.id).order(:start_time)
    assert_equal 3, top_staff_slots.size

    observed_order = top_staff_slots.map do |slot|
      if slot.duty?
        slot.post_id
      else
        slot.slot_type
      end
    end

    assert_equal [ post_a.id, "rest", post_b.id ], observed_order,
      "最もスコアの高いスタッフが、設定した通り「ポストA→休憩→ポストB」の順で回ること"
  end

  test "does not delete a manually created group that already had no posts" do
    RotationGroup.destroy_all
    Post.destroy_all
    post = Post.create!(name: "検証ゲート", required_count: 1, rotation_type: "single_post")
    post.post_activations.create!(active_date: Date.current)
    staffs(:one).work_histories.find_or_create_by!(work_date: Date.current)

    # このポストとは無関係に、まだ配置場所を割り当てていない準備中のグループ
    unrelated_empty_group = RotationGroup.create!(
      name: "準備中グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30
    )

    RotationScheduleGenerator.call_grouped_by_code(assignments: nil)

    assert RotationGroup.exists?(unrelated_empty_group.id), "無関係な空グループは消されないこと"
  end

  # --- calculate_time_slots ---

  # 「配置場所は固定」(rotation_style の stay)は 2026-11-26 に計算から外した。値が残っていても、ふつうに回る
  test "回り方の値が「配置場所は固定」のまま残ったローテーションも、全員が配置場所を順に回って休む" do
    Site.update_all(shared_relief: false)
    date = Date.current
    group = RotationGroup.create!(name: "検証の古い固定", rotation_type: "multi_post", rotation_style: :stay,
                                  start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    posts = %w[古い門 古い受付].map do |name|
      Post.create!(name:, required_count: 1, rotation_type: "multi_post", rotation_group_code: group.name)
        .tap { |post| post.post_activations.create!(active_date: date) }
    end
    people = 3.times.map { |i| Staff.create!(name: "古い固定#{i + 1}").tap { |s| s.work_histories.create!(work_date: date) } }
    assignments = posts.zip(people).to_h { |post, staff| [ post.id.to_s, [ staff.id ] ] }

    RotationScheduleGenerator.call_grouped_by_code(date:, assignments:)

    slots = group.slots_on(date).to_a
    people.each do |staff|
      mine = slots.select { |slot| slot.staff_id == staff.id }
      assert mine.any?(&:rest?), "#{staff.name}さんも休む"
    end
    keepers = people.first(2).select { |staff| slots.select { |slot| slot.staff_id == staff.id && slot.duty? }.map(&:post_id).uniq.size >= 2 }
    assert keepers.any?, "持ち場に留まらず、配置場所を順に回る"
    assert_nil SharedReliefScheduler.saved(group.site_id, date)["stay"], "「配置場所は固定」の記録は作らない"
  end

  def build_time_group(start_at, end_at, duration: 60)
    RotationGroup.create!(
      name: "検証コマ計算#{SecureRandom.hex(4)}",
      start_time: Time.zone.parse(start_at),
      end_time: Time.zone.parse(end_at),
      slot_duration_minutes: duration,
      rotation_type: "single_post"
    )
  end

  def slot_labels(group)
    RotationScheduleGenerator.new(group).send(:calculate_time_slots).map do |s, e|
      "#{s.strftime('%H:%M')}-#{e.strftime('%H:%M')}"
    end
  end

  test "time rule with nil end_time applies from its start until the end of the day" do
    group = build_time_group("08:00", "12:00")
    group.rotation_group_time_rules.create!(start_time: Time.zone.parse("10:00"), end_time: nil, slot_duration_minutes: 30)

    # 以前は r.end_time.hour で NoMethodError になっていた
    assert_equal %w[08:00-09:00 09:00-10:00 10:00-10:30 10:30-11:00 11:00-11:30 11:30-12:00], slot_labels(group)
  end

  test "time rule with end_time still applies only within its range" do
    group = build_time_group("08:00", "12:00")
    group.rotation_group_time_rules.create!(start_time: Time.zone.parse("09:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)

    assert_equal %w[08:00-09:00 09:00-09:30 09:30-10:00 10:00-11:00 11:00-12:00], slot_labels(group)
  end

  # 夜勤など終業が始業より前(日をまたぐ)設定は、翌日の終業までコマを作る(くわしくは NightShiftTest)
  test "終業が始業より前の班は夜勤として、翌朝の終業までコマができる" do
    group = build_time_group("22:00", "06:00")

    assert group.crosses_midnight?
    assert_equal %w[22:00-23:00 23:00-00:00 00:00-01:00 01:00-02:00 02:00-03:00 03:00-04:00 04:00-05:00 05:00-06:00], slot_labels(group)
  end

  test "day shift is not treated as overnight" do
    assert_not build_time_group("08:00", "17:00").crosses_midnight?
  end

  test "翌日の時間割を一括生成しても、今日の時間割・メンバーは消えない" do
    RotationGroup.destroy_all
    Post.destroy_all
    today = Date.current
    tomorrow = today.tomorrow

    post = Post.create!(name: "日付別ゲート", required_count: 1, rotation_type: "single_post")
    post.post_activations.create!(active_date: today)
    post.post_activations.create!(active_date: tomorrow)

    today_staff = staffs(:one)
    today_staff.work_histories.find_or_create_by!(work_date: today)
    tomorrow_staff = staffs(:two)
    tomorrow_staff.work_histories.find_or_create_by!(work_date: tomorrow)

    RotationScheduleGenerator.call_grouped_by_code(date: today)
    group = RotationGroup.find_by!(name: "日付別ゲート")
    today_slot_ids = group.slots_on(today).ids
    assert today_slot_ids.any?

    RotationScheduleGenerator.call_grouped_by_code(date: tomorrow)

    assert_equal today_slot_ids.sort, group.slots_on(today).ids.sort, "今日のコマはそのまま残ること"
    assert_equal [ today_staff.id ], group.slots_on(today).pluck(:staff_id).uniq
    assert_equal [ tomorrow_staff.id ], group.slots_on(tomorrow).pluck(:staff_id).uniq
    assert_equal [ today_staff.id ], group.staffs_on(today).ids
    assert_equal [ tomorrow_staff.id ], group.staffs_on(tomorrow).ids
  end

  test "時間割作成後に配置場所を不要にして作り直すと、その配置場所のコマはその日付から消える" do
    RotationGroup.destroy_all
    Post.destroy_all
    today = Date.current
    yesterday = today.yesterday

    kept = Post.create!(name: "残す門", required_count: 1, rotation_type: "single_post")
    dropped = Post.create!(name: "減らす門", required_count: 1, rotation_type: "single_post")
    [ today, yesterday ].each do |date|
      kept.post_activations.create!(active_date: date)
      dropped.post_activations.create!(active_date: date)
    end
    [ staffs(:one), staffs(:two) ].each do |staff|
      [ today, yesterday ].each { |date| staff.work_histories.find_or_create_by!(work_date: date) }
    end

    RotationScheduleGenerator.call_grouped_by_code(date: yesterday)
    RotationScheduleGenerator.call_grouped_by_code(date: today)
    dropped_group = RotationGroup.find_by!(name: "減らす門")
    yesterday_ids = dropped_group.slots_on(yesterday).ids
    assert dropped_group.slots_on(today).exists?

    dropped.post_activations.where(active_date: today).destroy_all
    RotationScheduleGenerator.call_grouped_by_code(date: today)

    assert_not dropped_group.slots_on(today).exists?, "不要にした配置場所の今日のコマは消えること"
    assert_empty dropped_group.staffs_on(today)
    assert_equal yesterday_ids.sort, dropped_group.slots_on(yesterday).ids.sort, "昨日の時間割は残ること"
    assert RotationGroup.find_by!(name: "残す門").slots_on(today).exists?
  end

  test "単一グループの再生成は、その日付のコマだけを作り直す" do
    group = RotationGroup.create!(name: "再生成検証", rotation_type: "single_post",
      start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 60)
    group.posts << posts(:one)
    yesterday = Date.current.yesterday
    group.set_staffs_on!(yesterday, [ staffs(:one).id ])
    group.set_staffs_on!(Date.current, [ staffs(:two).id ])

    assert RotationScheduleGenerator.new(group, date: yesterday).call
    yesterday_ids = group.slots_on(yesterday).ids

    assert RotationScheduleGenerator.new(group, date: Date.current).call
    assert RotationScheduleGenerator.new(group, date: Date.current).call

    assert_equal yesterday_ids.sort, group.slots_on(yesterday).ids.sort
    assert_equal [ staffs(:two).id ], group.slots_on(Date.current).pluck(:staff_id).uniq
  end

  test "D の人は、重要な配置場所のない班の休憩要員へ先に回す" do
    gate = Post.create!(name: "重要ゲート", required_count: 1, rotation_type: "single_post", important: true)
    lot = Post.create!(name: "駐車場", required_count: 1, rotation_type: "single_post")
    holders = [ Staff.create!(name: "ゲート担当"), Staff.create!(name: "駐車場担当") ]
    careful = Staff.create!(name: "要注意さん", grade_override: "D")
    plain = Staff.create!(name: "ふつうさん")
    assignments = { gate.id.to_s => [ holders[0].id ], lot.id.to_s => [ holders[1].id ] }

    # D の人が先に並んでいても、重要な配置場所の班には入れない
    data = RotationScheduleGenerator.build_cluster_data([ gate, lot ], [ *holders, careful, plain ], assignments)
    staff_of = ->(post) { data.values.find { |d| d[:posts].include?(post) }[:staffs] }
    assert_not_includes staff_of.(gate), careful
    assert_includes staff_of.(lot), careful
    assert_includes staff_of.(gate), plain
  end

  test "足りない席を待機から埋めるとき、重要な配置場所を含む班へはD の人を後回しにする" do
    gate = Post.create!(name: "重要ゲート", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園", important: true)
    lot = Post.create!(name: "東園駐車場", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園")
    careful = Staff.create!(name: "要注意さん", grade_override: "D")
    40.times { |n| careful.work_histories.create!(work_date: Date.current - 1 - n) } # 出勤が多く、ふだんなら先に選ばれる
    plain = Staff.create!(name: "ふつうさん")
    holder = Staff.create!(name: "ゲート担当")

    # 駐車場の席が空いたまま(手で外した形)。待機の2人のうち、要注意でない人で埋める
    data = RotationScheduleGenerator.build_cluster_data([ gate, lot ], [ holder, careful, plain ], { gate.id.to_s => [ holder.id ] }, hold_surplus: true)
    cluster, surplus = data
    assert_includes cluster.values.first[:staffs], plain
    assert_equal [ careful ], surplus
  end

  test "重要な配置場所を含む班でも、D の人しかいなければ席を埋める" do
    gate = Post.create!(name: "重要ゲート", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園", important: true)
    lot = Post.create!(name: "東園駐車場", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園")
    careful = Staff.create!(name: "要注意さん", grade_override: "D")
    holder = Staff.create!(name: "ゲート担当")

    cluster, = RotationScheduleGenerator.build_cluster_data([ gate, lot ], [ holder, careful ], { gate.id.to_s => [ holder.id ] }, hold_surplus: true)
    assert_includes cluster.values.first[:staffs], careful
  end

  test "足りない席を待機から埋めるときは、重要な配置場所を含む班を先に埋める" do
    lot = Post.create!(name: "駐車場", required_count: 1, rotation_type: "single_post")
    gate = Post.create!(name: "重要ゲート", required_count: 1, rotation_type: "single_post", important: true)
    careful = Staff.create!(name: "要注意さん", grade_override: "D")
    plain = Staff.create!(name: "ふつうさん")

    # 駐車場が先に並んでいても、重要ゲートが先に D でない人を取る
    cluster, = RotationScheduleGenerator.build_cluster_data([ lot, gate ], [ careful, plain ], {}, hold_surplus: true)
    staff_of = ->(post) { cluster.values.find { |d| d[:posts].include?(post) }[:staffs] }
    assert_equal [ plain ], staff_of.(gate)
    assert_equal [ careful ], staff_of.(lot)
  end
end
