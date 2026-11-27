require "test_helper"

class RotationGroupsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  setup do
    @post = Post.create!(name: "検証用ポスト", required_count: 1, rotation_type: "single_post")
    @post.post_activations.create!(active_date: Date.current)
    @staff1 = Staff.create!(name: "検証太郎", employee_number: "verify-1")
    @staff2 = Staff.create!(name: "検証花子", employee_number: "verify-2")

    @group = RotationGroup.create!(
      name: "検証グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("10:00"),
      slot_duration_minutes: 30
    )
    @group.post_ids = [ @post.id ]
    @group.staff_ids = [ @staff1.id, @staff2.id ]

    RotationScheduleGenerator.new(@group).call
  end

  test "changing a slot's duration and then reverting it keeps later slots aligned with staff assigned" do
    # 08:00のコマを40分交代に変更
    patch update_time_slot_rotation_group_url(@group), params: { start_time: "08:00", slot_duration_minutes: 40 }
    assert_redirected_to @group

    # 基本の交代時間(30分)に戻す
    patch update_time_slot_rotation_group_url(@group), params: { start_time: "08:00", slot_duration_minutes: 30 }
    assert_redirected_to @group

    # 例外ルールがDB上もきちんと消えていること
    assert_equal 0, @group.rotation_group_time_rules.count

    # 30分刻みのコマ境界どおりにスロットが作り直されており、
    # どのスロットにもスタッフが割り当たっていること(名前が消えていないこと)
    slots = @group.schedule_slots.order(:start_time)
    expected_starts = [ "08:00", "08:30", "09:00", "09:30" ]

    assert_equal expected_starts, slots.map { |s| s.start_time.strftime("%H:%M") }.uniq
    assert slots.all? { |s| s.staff_id.present? }, "全てのスロットにスタッフが割り当たっていること"
  end

  test "一覧は、回る配置場所の名前と数をその場で出す(基本情報だけ見る画面はもう無い)" do
    @group.update!(rotation_type: "multi_post")
    @post.update!(rotation_type: "multi_post", rotation_group_code: @group.name)

    get rotation_groups_url
    assert_response :success

    assert_select ".group-post-names", text: @post.name
    assert_match "（1カ所）", response.body
    assert_not Rails.application.routes.url_helpers.respond_to?(:overview_rotation_group_path)
    assert_select "a[href=?]", edit_post_path(@post, return_to: rotation_groups_path), count: 0
  end

  test "index only lists circulation (multi_post) groups, not the dedicated single_post/fixed ones" do
    assert_equal "single_post", @group.rotation_type, "前提: セットアップのグループは交代ありの配置のまま"

    get rotation_groups_url
    assert_response :success

    assert_select "td strong", text: @group.name, count: 0
  end

  test "board shows every rotation group's matrix on one page" do
    other_post = Post.create!(name: "検証用ポスト2", required_count: 1, rotation_type: "single_post")
    other_post.post_activations.create!(active_date: Date.current)
    other_group = RotationGroup.create!(
      name: "検証グループ2",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("10:00"),
      slot_duration_minutes: 30
    )
    other_group.post_ids = [ other_post.id ]
    other_group.staff_ids = [ @staff1.id ]
    RotationScheduleGenerator.new(other_group).call

    get board_rotation_groups_url(view: "place")
    assert_response :success

    assert_select "##{dom_id_for_board(@group)}"
    assert_select "##{dom_id_for_board(other_group)}"
  end

  test "board shows today's date in the heading" do
    get board_rotation_groups_url
    assert_response :success

    expected_label = ApplicationController.helpers.japanese_date_label(Date.current)
    assert_select "h1", text: /#{Regexp.escape(expected_label)}の時間割/
  end

  test "generate_by_code redirects to the combined board page" do
    # call_grouped_by_code は本日出勤しているスタッフのみを対象にするため、出勤登録しておく
    # (@postの本日必要フラグはsetupで既に有効化済み)
    @staff1.work_histories.create!(work_date: Date.current)
    @staff2.work_histories.create!(work_date: Date.current)

    post generate_by_code_rotation_groups_url

    assert_redirected_to board_rotation_groups_path
  end

  test "update_time_slot honors return_to so editing from the board page returns there" do
    patch update_time_slot_rotation_group_url(@group),
      params: { start_time: "08:00", slot_duration_minutes: 40, return_to: board_rotation_groups_path }

    assert_redirected_to board_rotation_groups_path
  end

  test "ng pairs are serialized in the { a:, b: } shape the drag JS expects" do
    staff_a = Staff.create!(name: "NG太郎", employee_number: "ng-1")
    staff_b = Staff.create!(name: "NG花子", employee_number: "ng-2")
    NgPair.create!(staff: staff_a, ng_staff: staff_b, reason: "テスト")

    get rotation_group_url(@group)
    assert_response :success

    board = css_select("##{dom_id_for_board(@group)}").first
    ng_pairs = JSON.parse(board["data-ng-pairs"])

    assert_includes ng_pairs, { "a" => staff_a.id, "b" => staff_b.id, "reason" => "テスト" }
  end

  test "adding a post via group edit keeps it merged after the next bulk generation" do
    main_post = Post.create!(name: "正門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "GROUP_JOIN")
    group = RotationGroup.create!(
      name: "GROUP_JOIN",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    group.post_ids = [ main_post.id ]

    solo_post = Post.create!(name: "東園巡回", required_count: 1, rotation_type: "single_post")
    [ main_post, solo_post ].each { |p| p.post_activations.create!(active_date: Date.current) }

    patch rotation_group_url(group), params: {
      rotation_group: {
        name: group.name, start_time: "08:00", end_time: "17:00", slot_duration_minutes: 30,
        post_ids: [ main_post.id, solo_post.id ]
      }
    }
    assert_redirected_to rotation_groups_url

    # グループ編集で追加したら、ポスト自身のrotation_type/rotation_group_codeも
    # このグループに合わせて更新されていること
    solo_post.reload
    assert_equal "multi_post", solo_post.rotation_type
    assert_equal "GROUP_JOIN", solo_post.rotation_group_code

    # 一括生成をかけ直しても、別グループに切り出されず同じグループのままであること
    @staff1.work_histories.find_or_create_by!(work_date: Date.current)
    RotationScheduleGenerator.call_grouped_by_code(assignments: nil)

    group.reload
    assert_includes group.posts, solo_post
    assert_not RotationGroup.where(name: "東園巡回").exists?, "別グループが新規作成されていないこと"
  end

  test "removing a post via group edit resets it back to single_post rotation without double-booking" do
    post_a = Post.create!(name: "正門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "GROUP_LEAVE")
    post_b = Post.create!(name: "東園巡回", required_count: 1, rotation_type: "multi_post", rotation_group_code: "GROUP_LEAVE")
    post_c = Post.create!(name: "西口", required_count: 1, rotation_type: "multi_post", rotation_group_code: "GROUP_LEAVE")
    group = RotationGroup.create!(
      name: "GROUP_LEAVE",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    group.post_ids = [ post_a.id, post_b.id, post_c.id ]
    # セットアップのグループとは別の人で回す(同じ人を2つのグループに入れない)
    members = %w[循環一 循環二 循環三].map { |name| Staff.create!(name:) }
    group.staff_ids = members.map(&:id)
    RotationScheduleGenerator.new(group).call

    patch rotation_group_url(group), params: {
      rotation_group: {
        name: group.name, start_time: "08:00", end_time: "17:00", slot_duration_minutes: 30,
        post_ids: [ post_a.id, post_c.id ]
      }
    }
    assert_redirected_to rotation_groups_url

    post_b.reload
    assert_equal "single_post", post_b.rotation_type
    assert_nil post_b.rotation_group_code
    assert_not_includes group.reload.posts, post_b

    # 外した配置場所は、その名前の単独グループに入る。元のグループのスタッフは
    # 引き継がない(同じ人が同じ時間に二重に配置される事故を防ぐため)
    solo_group = RotationGroup.find_by!(name: post_b.name)
    assert_equal "single_post", solo_group.rotation_type
    assert_includes solo_group.posts, post_b
    assert_empty solo_group.staffs
    assert_not group.schedule_slots.where(post: post_b).exists?

    double_booked = ScheduleSlot.where(staff_id: members.map(&:id))
      .group_by { |slot| [ slot.staff_id, slot.work_date, slot.start_time ] }.select { |_, slots| slots.size > 1 }
    assert_empty double_booked, "同じ時間帯に同じスタッフが複数の枠に配置されていないこと"
  end

  test "交代ありの配置場所を2カ所選んで循環グループを作ると、両方がそのグループで回り、元の単独のグループから外れる" do
    gate = Post.create!(name: "正門", rotation_type: "single_post")
    east = Post.create!(name: "東口", rotation_type: "single_post")
    [ gate, east ].each { |post| RotationGroup.for_post!(post) }

    assert_difference("RotationGroup.multi_post.count", 1) do
      post rotation_groups_url, params: { rotation_group: { name: "正門・東口", start_time: "08:00", end_time: "17:00",
                                                            slot_duration_minutes: 30, post_ids: [ gate.id, east.id ] } }
    end
    assert_redirected_to rotation_groups_url

    group = RotationGroup.find_by!(name: "正門・東口")
    assert group.multi_post?
    assert_equal [ gate, east ].sort, group.posts.sort
    [ gate, east ].each do |post|
      assert_equal [ "multi_post", "正門・東口" ], [ post.reload.rotation_type, post.rotation_group_code ]
      assert_equal [ group ], post.rotation_groups.to_a, "元の単独のグループには残っていないこと"
    end
  end

  test "循環グループは、1カ所だけ・交代なしの配置・ほかのグループの配置場所・配置場所と同じ名前では作れない" do
    gate = Post.create!(name: "正門", rotation_type: "single_post")
    east = Post.create!(name: "東口", rotation_type: "single_post")
    monitor = Post.create!(name: "モニター室", rotation_type: "fixed")
    taken = Post.create!(name: "西口", rotation_type: "multi_post", rotation_group_code: "西エリア")
    RotationGroup.for_post!(taken)

    attempts = {
      "配置場所を2カ所以上" => { name: "A", post_ids: [ gate.id ] },
      "交代なしの配置はローテーションに入れられません" => { name: "B", post_ids: [ gate.id, monitor.id ] },
      "ほかのローテーションに入っています" => { name: "C", post_ids: [ gate.id, taken.id ] },
      "ほかのローテーションか配置場所で使われています" => { name: "正門", post_ids: [ gate.id, east.id ] }
    }
    attempts.each do |message, attrs|
      assert_no_difference("RotationGroup.count", message) do
        post rotation_groups_url, params: { rotation_group: attrs.merge(start_time: "08:00", end_time: "17:00", slot_duration_minutes: 30) }
      end
      assert_response :unprocessable_content
      assert_match message, response.body
    end
    assert_equal "single_post", gate.reload.rotation_type
  end

  test "循環グループの名前を変えると、配置場所側のグループ名もそろう" do
    posts = %w[正門 東口].map { |name| Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "旧名") }
    group = posts.map { |post| RotationGroup.for_post!(post) }.first

    patch rotation_group_url(group), params: { rotation_group: { name: "新名", start_time: "08:00", end_time: "17:00",
                                                                 slot_duration_minutes: 30, post_ids: posts.map(&:id) } }

    assert_equal "新名", group.reload.name
    assert_equal %w[新名 新名], posts.map { |post| post.reload.rotation_group_code }
    assert_equal posts.sort, group.posts.sort
  end

  test "ローテーションの編集で時刻・交代の間隔を変えると、時間割を作り直して知らせ、元の画面へ戻る(夜勤になったら注意も出す)" do
    posts = %w[検証正門 検証東口].map do |name|
      Post.create!(name:, required_count: 1, rotation_type: "multi_post", rotation_group_code: "検証回り")
          .tap { |post| post.post_activations.create!(active_date: Date.current) }
    end
    group = posts.map { |post| RotationGroup.for_post!(post) }.first
    group.update!(start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    group.staff_ids = [ @staff1.id, @staff2.id ]
    RotationScheduleGenerator.new(group).call
    assert group.slots_on(Date.current).exists?

    get edit_rotation_group_url(group, return_to: board_rotation_groups_path)
    assert_select "a.back-link[href=?]", board_rotation_groups_path
    assert_select "input[name=return_to][value=?]", board_rotation_groups_path
    assert_match "の時間割をこの時間で作り直します", response.body

    patch rotation_group_url(group), params: {
      return_to: board_rotation_groups_path,
      rotation_group: { name: "検証回り", start_time: "22:00", end_time: "06:00", slot_duration_minutes: 60, post_ids: posts.map(&:id) }
    }

    assert_redirected_to board_rotation_groups_path
    assert_equal "ローテーション「検証回り」を更新し、時間割に反映しました。", flash[:notice]
    assert_match "（翌日の6:00まで・夜勤）として時間割を作ります", flash[:alert]
    assert_equal 60, group.reload.slot_duration_minutes
    starts = group.slots_on(Date.current).map(&:start_minute).uniq.sort
    assert_equal 22 * 60, starts.first
    assert starts.each_cons(2).all? { |a, b| b - a == 60 }, "60分ごとのコマに作り直す: #{starts.inspect}"
    follow_redirect!

    # 戻り先が無ければ、これまでどおり一覧へ
    patch rotation_group_url(group), params: {
      rotation_group: { name: "検証回り", start_time: "22:00", end_time: "06:00", slot_duration_minutes: 60, post_ids: posts.map(&:id) }
    }
    assert_redirected_to rotation_groups_url
    assert_nil flash[:alert]
  end

  test "配置場所の画面から開いた編集は、保存・キャンセル・戻るで配置場所の画面へ戻る" do
    posts = %w[検証正門 検証東口].map { |name| Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "検証回り") }
    group = posts.map { |post| RotationGroup.for_post!(post) }.first

    get edit_rotation_group_url(group, return_to: posts_path)
    assert_select "input[name=return_to][value=?]", posts_path
    assert_select "a[href=?]", posts_path, text: "キャンセル"
    assert_select "a.back-link[href=?]", posts_path
    assert_match "ここで加えた配置場所は、明日以降もずっとこのローテーションで回ります。", response.body

    patch rotation_group_url(group), params: {
      return_to: posts_path,
      rotation_group: { name: "検証回り", start_time: "08:00", end_time: "17:00", slot_duration_minutes: 30, post_ids: posts.map(&:id) }
    }
    assert_redirected_to posts_path

    # 外のサイトへは戻さない(一覧へ)
    patch rotation_group_url(group), params: {
      return_to: "https://evil.example.com/",
      rotation_group: { name: "検証回り", start_time: "08:00", end_time: "17:00", slot_duration_minutes: 30, post_ids: posts.map(&:id) }
    }
    assert_redirected_to rotation_groups_url
  end

  test "編集の「回る配置場所」は、このローテーションの配置場所 → どこにも入っていない配置場所 → ほかのローテーションの配置場所の順" do
    own = %w[検証ん東口 検証あ正門].map { |name| Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "検証回り") }
    group = own.map { |post| RotationGroup.for_post!(post) }.first
    free = Post.create!(name: "検証い搬入口", rotation_type: "single_post")
    taken = Post.create!(name: "検証あ西口", rotation_type: "multi_post", rotation_group_code: "検証西")
    RotationGroup.for_post!(taken)

    get edit_rotation_group_url(group, return_to: posts_path)
    ids = css_select(".checkbox-grid input[type=checkbox]").map { |input| input["value"].to_i }
    expected_head = own.sort_by(&:name).map(&:id)
    assert_equal expected_head, ids.first(2), "このローテーションの配置場所が先頭"
    assert ids.index(free.id) < ids.index(taken.id), "どこにも入っていない配置場所は、ほかのローテーションの配置場所より前"
    assert_equal taken.id, ids.last
    singles = ids.drop(2).take_while { |id| id != taken.id }
    assert singles.all? { |id| !Post.find(id).in_cycle? }, "真ん中はどこにも入っていない配置場所だけ"

    # 選び方の決まりは今のまま(このローテーションの分は選んだ状態、ほかのローテーションの分は選べない)
    own.each { |post| assert_select "input#cycle_post_#{post.id}[checked]" }
    assert_select "input#cycle_post_#{free.id}:not([checked]):not([disabled])"
    assert_select "input#cycle_post_#{taken.id}[disabled]"
    assert_match "「検証西」で使用中", response.body
  end

  test "作成画面では、ほかのグループの配置場所は選べず、交代なしの配置は出ない" do
    Post.create!(name: "モニター室", rotation_type: "fixed")
    taken = Post.create!(name: "西口", rotation_type: "multi_post", rotation_group_code: "西エリア")

    get new_rotation_group_url
    assert_response :success
    assert_select "input[type=checkbox][value=?][disabled]", taken.id.to_s
    assert_match "「西エリア」で使用中", response.body
    assert_no_match "モニター室", response.body
  end

  test "一覧の［編集］はローテーションの編集だけ(時間割の設定の画面は無い)" do
    @group.update!(rotation_type: "multi_post")

    get rotation_groups_url
    assert_response :success

    assert_select "a[href=?]", edit_rotation_group_path(@group), text: "編集"
    assert_no_match "時間割の設定", response.body
    assert_not_respond_to self, :edit_settings_rotation_group_path
  end

  test "交代ありの配置の編集の戻る・キャンセルは、アプリの中の戻り先だけを使う" do
    # 戻る・キャンセルのリンク先は return_to を使うが、外のサイトや javascript: は使わずに時間割の画面へ戻す
    get edit_rotation_group_url(@group, return_to: board_rotation_groups_path)
    assert_select "a.back-link[href=?]", board_rotation_groups_path
    assert_select "a[href=?]", board_rotation_groups_path, text: "キャンセル"
    assert_select "input[name=return_to][value=?]", board_rotation_groups_path

    [ "javascript:alert(1)", "//evil.example.com", "https://evil.example.com", "/\t/evil.example.com", "/\n/evil.example.com" ].each do |bad|
      get edit_rotation_group_url(@group, return_to: bad)
      assert_select "a.back-link[href=?]", rotation_group_path(@group)
      assert_select "a[href=?]", bad, count: 0
    end
  end

  test "交代ありの配置の編集は、時刻と交代の間隔だけ(名前・回る配置場所・スタッフは出さず、送っても変えない)" do
    # スタッフの割り振りは配置の画面の一括生成が担い、名前と回る配置場所は配置場所の画面で決まる
    get edit_rotation_group_url(@group)
    assert_response :success
    assert_select "input[name=?]", "rotation_group[staff_ids][]", count: 0
    assert_select "input[name=?]", "rotation_group[name]", count: 0
    assert_select "input[name=?]", "rotation_group[post_ids][]", count: 0
    assert_select "input[name=?]", "rotation_group[start_time]"
    assert_select "input[name=?]", "rotation_group[end_time]"
    assert_select "input[name=?]", "rotation_group[slot_duration_minutes]"

    other_staff = Staff.create!(name: "検証次郎", employee_number: "verify-3")

    patch rotation_group_url(@group), params: {
      rotation_group: {
        name: "別の名前", start_time: "08:00", end_time: "10:00", slot_duration_minutes: 30,
        staff_ids: [ other_staff.id ]
      }
    }

    # staff_ids・名前を送っても無視され、元のままであること
    @group.reload
    assert_equal "検証グループ", @group.name
    assert_equal [ @staff1.id, @staff2.id ].sort, @group.staff_ids.sort
  end

  test "交代ありの配置の時刻・交代の間隔を変えると、時間割を作り直して知らせ、元の画面へ戻る" do
    patch rotation_group_url(@group), params: {
      return_to: board_rotation_groups_path,
      rotation_group: { start_time: "08:00", end_time: "10:00", slot_duration_minutes: 60 }
    }

    assert_redirected_to board_rotation_groups_path
    assert_equal "「検証グループ」の時間を更新し、時間割に反映しました。", flash[:notice]
    assert_equal %w[08:00 09:00], @group.reload.schedule_slots.where(work_date: Date.current).order(:start_time).map { |slot| slot.start_time.strftime("%H:%M") }.uniq
  end

  test "新しく終了時刻が開始時刻より前になったら、夜勤として作ることを注意の知らせで出す(打ち間違いに気付けるように)" do
    patch rotation_group_url(@group), params: {
      rotation_group: { start_time: "17:00", end_time: "08:00", slot_duration_minutes: 60 }
    }

    assert_redirected_to rotation_group_url(@group)
    assert_match(/17:00〜翌08:00（翌日の8:00まで・夜勤）として時間割を作ります。日付は始まった日の時間割になります。打ち間違いでないか確かめてください。/, flash[:alert])
  end

  test "開始時刻と終了時刻が同じなら、24時間の勤務と注意の知らせで出す" do
    patch rotation_group_url(@group), params: {
      rotation_group: { start_time: "09:00", end_time: "09:00", slot_duration_minutes: 60 }
    }

    assert_match(/開始時刻と終了時刻が同じなので、09:00〜翌09:00（24時間）の勤務として時間割を作ります/, flash[:alert])
  end

  test "もともと夜勤の班の設定を保存し直したときは、注意の知らせを出さない" do
    @group.update!(start_time: Time.zone.parse("22:00"), end_time: Time.zone.parse("06:00"))
    patch rotation_group_url(@group), params: {
      rotation_group: { start_time: "22:00", end_time: "06:00", slot_duration_minutes: 30 }
    }

    assert_nil flash[:alert]
  end

  test "交代の間隔は5分以上(4分では保存できない)" do
    patch rotation_group_url(@group), params: {
      rotation_group: { start_time: "08:00", end_time: "17:00", slot_duration_minutes: 4 }
    }
    assert_response :unprocessable_entity
    assert_not_equal 4, @group.reload.slot_duration_minutes

    patch update_time_slot_rotation_group_url(@group), params: { start_time: "09:00", slot_duration_minutes: 4 }
    assert_match "交代の間隔は5分以上にしてください", flash[:alert]
  end

  test "saving a normal day shift shows no overnight warning" do
    patch rotation_group_url(@group), params: {
      rotation_group: { start_time: "08:00", end_time: "12:00", slot_duration_minutes: 60 }
    }

    assert_redirected_to rotation_group_url(@group)
    assert_nil flash[:alert]
  end

  test "deleting a group disbands its posts so they don't silently reform the same group" do
    other_post = Post.create!(name: "正門出口", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園エリア")
    group = RotationGroup.create!(
      name: "東園エリア",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    @post.update!(rotation_type: "multi_post", rotation_group_code: group.name)
    group.post_ids = [ @post.id, other_post.id ]
    group.staff_ids = [ @staff1.id, @staff2.id ]
    RotationScheduleGenerator.new(group).call
    group_id = group.id

    delete rotation_group_url(group)
    assert_redirected_to rotation_groups_url

    assert_not RotationGroup.exists?(group_id)

    # 削除されたグループの担当ポストは交代ありの配置に戻り、
    # 同じ名前のグループへ勝手に再編成されたりしないこと
    @post.reload
    other_post.reload
    assert_equal "single_post", @post.rotation_type
    assert_nil @post.rotation_group_code
    assert_equal "single_post", other_post.rotation_type
    assert_nil other_post.rotation_group_code

    # 配置の画面でも「循環グループ」としては表示されないこと
    @staff1.work_histories.find_or_create_by!(work_date: Date.current)
    post daily_plan_rotation_path, params: { policy: "standard" }
    get rotation_path
    assert_response :success
    assert_select ".cluster-title", text: "東園エリア", count: 0
  end

  test "add_staff adds an unassigned staff to the group and regenerates its schedule" do
    # 始業前(1コマ目より前)なので、今までどおり1日分を作り直す
    travel_to Time.zone.now.change(hour: 7, min: 0)
    orphan = Staff.create!(name: "検証孤立太郎", employee_number: "add-staff-1")
    orphan.work_histories.find_or_create_by!(work_date: Date.current)

    post add_staff_rotation_group_url(@group), params: { staff_id: orphan.id }
    assert_response :success

    @group.reload
    assert_includes @group.staff_ids, orphan.id
    assert_nil @group.rotation_group_staffs.find_by(staff: orphan).arrival_minute, "1日分を作り直したときは、最初のコマから(来る時刻は残さない)"
    assert @group.schedule_slots.where(staff_id: orphan.id).exists?, "追加したスタッフの時間割が作られていること"
    assert @group.schedule_slots.where(staff_id: orphan.id, start_time: Time.zone.parse("08:00")).exists?, "1コマ目から入る"
  end

  test "当日の朝にローテーションへ人を足すと、今の時刻の次の交代から後だけ組み直し、前のコマは変えない" do
    travel_to Time.zone.now.change(hour: 8, min: 40)
    snapshot = -> { @group.schedule_slots.where(work_date: Date.current).map { |s| [ s.staff_id, s.start_label, s.slot_type, s.post_id ] }.sort }
    before = snapshot.call
    orphan = Staff.create!(name: "検証遅れ太郎", employee_number: "add-staff-late")
    orphan.work_histories.find_or_create_by!(work_date: Date.current)

    post add_staff_rotation_group_url(@group), params: { staff_id: orphan.id }
    assert_response :success

    early = ->(rows) { rows.select { |row| row[1] < "09:00" } }
    assert_equal early.(before), early.(snapshot.call), "9:00 より前は1マスも変わらない"
    assert_equal [ "09:00", "09:30" ], @group.schedule_slots.where(staff_id: orphan.id).map(&:start_label).sort
    assert_match "09:00から後の時間割を組み直しました", flash[:notice]
  end

  test "時間割が始まってから今より前の時刻を選んでも、済んだコマは変えず、今の次の交代から入れて知らせる" do
    travel_to Time.zone.now.change(hour: 8, min: 40)
    orphan = Staff.create!(name: "検証前時刻太郎", employee_number: "add-staff-past")
    orphan.work_histories.find_or_create_by!(work_date: Date.current)

    post add_staff_rotation_group_url(@group), params: { staff_id: orphan.id, arrival: "08:00" }
    assert_response :success
    assert_equal [ "09:00", "09:30" ], @group.schedule_slots.where(staff_id: orphan.id).map(&:start_label).sort
    assert_match "09:00から後", flash[:notice]
  end

  test "時間割の外の来る時刻を選んだら、ローテーションに入れずに案内する" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    orphan = Staff.create!(name: "検証範囲外太郎", employee_number: "add-staff-out")
    orphan.work_histories.find_or_create_by!(work_date: Date.current)

    post add_staff_rotation_group_url(@group), params: { staff_id: orphan.id, arrival: "23:00" }
    assert_response :unprocessable_entity
    assert_equal "来る時刻は 08:00〜09:30 の間で選んでください。", response.parsed_body["message"]
    assert_not_includes @group.reload.staff_ids, orphan.id
  end

  test "最後のコマが始まったあとは、ローテーションに入れずに案内する" do
    travel_to Time.zone.now.change(hour: 9, min: 45)
    before = @group.schedule_slots.count
    orphan = Staff.create!(name: "検証遅すぎ太郎", employee_number: "add-staff-late2")
    orphan.work_histories.find_or_create_by!(work_date: Date.current)

    post add_staff_rotation_group_url(@group), params: { staff_id: orphan.id }
    assert_response :unprocessable_entity
    assert_match "最後のコマが始まっているため", response.parsed_body["message"]
    assert_not_includes @group.reload.staff_ids, orphan.id
    assert_equal before, @group.schedule_slots.count
  end

  test "出勤していない人・もうローテーションに入っている人は入れない" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    resting = Staff.create!(name: "検証休み太郎", employee_number: "add-staff-off")

    post add_staff_rotation_group_url(@group), params: { staff_id: resting.id }
    assert_response :unprocessable_entity
    assert_not_includes @group.reload.staff_ids, resting.id

    @staff1.work_histories.find_or_create_by!(work_date: Date.current)
    other = RotationGroup.create!(name: "検証別グループ", start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    post add_staff_rotation_group_url(other), params: { staff_id: @staff1.id }
    assert_response :unprocessable_entity
    assert_not_includes other.reload.staff_ids, @staff1.id
  end

  test "来る時刻を選んで人を足すと、その時刻から後だけ組み直す" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    orphan = Staff.create!(name: "検証予定太郎", employee_number: "add-staff-plan")
    orphan.work_histories.find_or_create_by!(work_date: Date.current)

    post add_staff_rotation_group_url(@group), params: { staff_id: orphan.id, arrival: "09:30" }
    assert_response :success

    assert_equal [ "09:30" ], @group.schedule_slots.where(staff_id: orphan.id).map(&:start_label)
    assert_equal 9 * 60 + 30, @group.rotation_group_staffs.find_by(staff: orphan, work_date: Date.current).arrival_minute, "来る時刻を残す"
  end

  test "add_staff returns an error for an unknown staff" do
    post add_staff_rotation_group_url(@group), params: { staff_id: 0 }
    assert_response :not_found
  end

  test "board and show list attending staff who belong to no group" do
    orphan = Staff.create!(name: "検証孤立花子", employee_number: "add-staff-2")
    orphan.work_histories.find_or_create_by!(work_date: Date.current)

    get board_rotation_groups_url
    assert_response :success
    assert_select "#unassigned-pool", text: /検証孤立花子/

    get rotation_group_url(@group)
    assert_response :success
    assert_select "#unassigned-pool", text: /検証孤立花子/
    # 来る時刻は、［入れる］で移る出勤登録の画面で選ぶ
    assert_select "#unassigned-pool a[href=?]", staffs_path(add: 1, return_to: rotation_group_path(@group)), text: "入れる"
  end

  test "board and show do not list a staff who already belongs to a group" do
    get board_rotation_groups_url
    assert_response :success
    assert_select "ul[data-drag-group=?] li[data-staff-id=?]", "unassigned-staff-pool", @staff1.id.to_s, count: 0
  end

  test "edit_sequence shows the current post order" do
    post_b = Post.create!(name: "検証用ポスト2", required_count: 1, rotation_type: "multi_post")
    @group.post_ids = [ @post.id, post_b.id ]

    get edit_sequence_rotation_group_url(@group)
    assert_response :success

    assert_select "input[name=?][value=?]", "sequence_items[]", "post_#{@post.id}"
    assert_select "input[name=?][value=?]", "sequence_items[]", "post_#{post_b.id}"
  end

  test "update_sequence saves a custom order including a rest marker and regenerates the schedule" do
    post_b = Post.create!(name: "検証用ポスト2", required_count: 1, rotation_type: "multi_post")
    @group.post_ids = [ @post.id, post_b.id ]

    patch update_sequence_rotation_group_url(@group), params: {
      sequence_items: [ "post_#{post_b.id}", "rest", "post_#{@post.id}" ]
    }
    assert_redirected_to @group

    @group.reload
    assert_equal [
      { "type" => "post", "post_id" => post_b.id },
      { "type" => "rest" },
      { "type" => "post", "post_id" => @post.id }
    ], @group.sequence_items

    # 時間割もこの並び順で作り直されていること
    slots_at_first_time = @group.schedule_slots.order(:start_time, :id).group_by(&:start_time).values.first
    assert slots_at_first_time.present?, "時間割が作り直されていること"
  end

  test "update_sequence honors return_to" do
    patch update_sequence_rotation_group_url(@group),
      params: { sequence_items: [ "post_#{@post.id}" ], return_to: board_rotation_groups_path }

    assert_redirected_to board_rotation_groups_path
  end

  private

  def dom_id_for_board(group)
    "rotation-board-#{group.id}"
  end

  test "循環グループを削除すると、配置場所一覧にも残らない" do
    member = Post.create!(name: "削除検証の門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "削除する巡回")
    group = RotationGroup.for_post!(member)

    delete rotation_group_path(group)

    assert_not RotationGroup.exists?(group.id)
    assert_equal "single_post", member.reload.rotation_type

    get posts_path
    assert_response :success
    assert_no_match "削除する巡回", response.body
  end

  test "時間割ボードは編集中の日付のコマだけを表示し、過去の日付の時間割も見られる" do
    yesterday = Date.current.yesterday
    @group.slots_on(Date.current).destroy_all
    @group.schedule_slots.create!(staff: @staff1, post: @group.posts.first, start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("08:30"), slot_type: :duty, work_date: yesterday)

    patch work_date_path, params: { date: yesterday.iso8601 }
    get board_rotation_groups_path
    assert_response :success
    assert_select "h1.page-title", text: /#{yesterday.month}月#{yesterday.day}日/
    assert_match @staff1.name, response.body

    patch work_date_path, params: { shift: "today" }
    get rotation_group_path(@group)
    assert_response :success
    assert_no_match(/#{Regexp.escape(@staff1.name)}/, response.body)
  end

  test "別の班のコマと入れ替えると、その時間のマスには入れ替えた相手の名前が出る(ほかの班へ行った人はこの表に出さない)" do
    other_post = Post.create!(name: "駐車場検証", required_count: 1, rotation_type: "single_post")
    other = RotationGroup.create!(name: "駐車場検証G", start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    helper = Staff.create!(name: "応援三郎", employee_number: "verify-3")
    other_slot = other.schedule_slots.create!(staff: helper, post: other_post, slot_type: :duty, work_date: Date.current,
      start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("08:30"))
    other.schedule_slots.create!(staff: helper, post: other_post, slot_type: :duty, work_date: Date.current,
      start_time: Time.zone.parse("08:30"), end_time: Time.zone.parse("09:00"))
    mine = @group.slots_on(Date.current).find_by!(staff: @staff1, start_time: Time.zone.parse("08:00"))

    patch swap_schedule_slot_path(mine), params: { target_slot_id: other_slot.id }, as: :json
    assert_response :success

    get rotation_group_path(@group)
    row = css_select(".place-matrix-table tbody tr").find { |tr| tr.at_css(".time-start").text.strip == "08:00" }
    names = row.css("td .slot-name").map { |el| el.text.strip }
    assert_includes names, helper.name
    assert_not_includes names, @staff1.name
    assert_select ".staff-slot-elsewhere", 0
  end

  test "時間割の画面で、班の配置場所のスタッフ向けの説明を開ける" do
    get board_rotation_groups_url(view: "place")
    assert_select ".post-guide-list", false

    @post.update!(staff_guide: "入館証を確認")
    get board_rotation_groups_url(view: "place")
    assert_select ".post-guide-list.no-print details.post-guide summary", text: "検証用ポスト"
    assert_select ".post-guide-list .post-guide-body", text: "入館証を確認"
    # 人ごとの表で配置場所の名前を押したときの、その配置場所の時間割にも出す
    get board_rotation_groups_url(post_id: @post.id)
    assert_select ".post-board .post-board-guide", text: /入館証を確認/
  end
end
