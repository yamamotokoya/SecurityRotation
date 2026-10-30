require "test_helper"

class PostsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  setup do
    @post = posts(:one)
  end

  test "should get index" do
    get posts_url
    assert_response :success
  end

  test "should get new" do
    get new_post_url
    assert_response :success
  end

  test "should create post" do
    assert_difference("Post.count") do
      post posts_url, params: { post: { min_score: @post.min_score, name: @post.name, notes: @post.notes, required_count: @post.required_count, rotation_type: @post.rotation_type } }
    end

    # ★ 修正: 作成・更新後は詳細画面ではなく配置場所一覧へ戻る仕様に
    # なっているため、scaffold 時代の期待値(post_url)から合わせる
    assert_redirected_to posts_url
  end

  test "should show post" do
    get post_url(@post)
    assert_response :success
  end

  test "should get edit" do
    get edit_post_url(@post)
    assert_response :success
  end

  test "show page warns before deleting that the schedule will be reset" do
    get post_url(@post)
    assert_response :success
    assert_select "form[action=?] button[data-turbo-confirm]", post_path(@post)
  end

  test "should update post" do
    patch post_url(@post), params: { post: { min_score: @post.min_score, name: @post.name, notes: @post.notes, required_count: @post.required_count, rotation_type: @post.rotation_type } }
    assert_redirected_to posts_url
  end

  test "should destroy post" do
    assert_difference("Post.count", -1) do
      delete post_url(@post)
    end

    assert_redirected_to posts_url
  end

  test "destroying the last post in a group deletes the now-empty group and its schedule" do
    group = RotationGroup.create!(
      name: "検証削除グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("10:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    @post.update!(rotation_type: "multi_post", rotation_group_code: group.name)
    group.post_ids = [ @post.id ]
    group.staff_ids = [ staffs(:one).id, staffs(:two).id ]
    RotationScheduleGenerator.new(group).call
    assert group.schedule_slots.exists?
    group_id = group.id

    delete post_url(@post)
    assert_redirected_to posts_url

    assert_not RotationGroup.exists?(group_id), "担当ポストが1つも残らなくなったグループは削除されていること"
    assert_match(/検証削除グループ.*削除しました/, flash[:notice])
  end

  test "warns about staff left with no group when the disbanded group was their only one" do
    group = RotationGroup.create!(
      name: "検証孤立グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("10:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    @post.update!(rotation_type: "multi_post", rotation_group_code: group.name)
    group.post_ids = [ @post.id ]

    solo_staff = Staff.create!(name: "検証専任", employee_number: "orphan-verify-1")
    other_post = Post.create!(name: "検証別ポスト", required_count: 1, rotation_type: "multi_post", rotation_group_code: "検証別グループ")
    other_group = RotationGroup.create!(
      name: "検証別グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("10:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    other_group.post_ids = [ other_post.id ]

    shared_staff = Staff.create!(name: "検証兼務", employee_number: "orphan-verify-2")
    other_group.staff_ids = [ shared_staff.id ]
    group.staff_ids = [ solo_staff.id, shared_staff.id ]
    RotationScheduleGenerator.new(group).call

    delete post_url(@post)
    assert_redirected_to posts_url

    assert_match(/検証専任/, flash[:notice])
    assert_no_match(/検証兼務/, flash[:notice], "他のグループにも所属しているスタッフは警告に含めない")
  end

  test "destroying one post out of a multi-post group leaves the group and its other posts intact" do
    other_post = Post.create!(name: "検証残るポスト", required_count: 1, rotation_type: "multi_post", rotation_group_code: "検証削除グループ2")
    group = RotationGroup.create!(
      name: "検証削除グループ2",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("10:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    @post.update!(rotation_type: "multi_post", rotation_group_code: group.name)
    group.post_ids = [ @post.id, other_post.id ]
    group.staff_ids = [ staffs(:one).id, staffs(:two).id ]
    RotationScheduleGenerator.new(group).call
    group_id = group.id

    delete post_url(@post)
    assert_redirected_to posts_url

    assert RotationGroup.exists?(group_id), "他のポストが残っているグループは削除されないこと"
    group.reload
    assert_includes group.posts, other_post
    assert_not ScheduleSlot.where(post_id: @post.id).exists?, "削除したポスト分のコマは残っていないこと"

    # 削除したポストを担当していた時間帯のスタッフが「どこにも配置されない」
    # 穴にならないよう、その場で時間割を作り直していること
    time_slots = group.schedule_slots.pluck(:start_time).uniq
    time_slots.each do |t|
      staff_ids_at_t = group.schedule_slots.where(start_time: t).pluck(:staff_id)
      assert_equal [ staffs(:one).id, staffs(:two).id ].sort, staff_ids_at_t.sort,
        "#{t.strftime('%H:%M')}の枠で出勤スタッフ全員がどこかに配置されていること"
    end

    assert_match(/時間割を作り直しました/, flash[:notice])
  end

  test "new form shows a message when there are no existing cycling groups to join" do
    RotationGroup.where(rotation_type: "multi_post").destroy_all

    get new_post_url
    assert_response :success
    assert_match(/まだ循環グループがありません/, response.body)
  end

  test "new form lists existing cycling groups to join" do
    group = RotationGroup.create!(
      name: "東園エリア",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )

    get new_post_url
    assert_response :success
    assert_select "select#post_rotation_group_code_existing option[value=?]", group.name
  end

  test "new group name field carries the JS target the rotation-membership controller needs" do
    # data-rotation-membership-target="newInput" が抜けていると、JS側の
    # connect()がエラーで止まり、既存グループ用セレクトが無効化されないまま
    # 残る→新規グループ名の入力が空セレクトの値で上書きされて保存されない
    # という不具合が実際に起きた(ブラウザで再現・修正済み)。テンプレートから
    # このdata属性が再び消えないようにするガード。
    get new_post_url
    assert_response :success
    assert_select "input#post_rotation_group_code_new[data-rotation-membership-target=?]", "newInput"
  end

  test "edit form pre-selects joining the existing group the post already belongs to" do
    group = RotationGroup.create!(
      name: "東園エリア",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    @post.update!(rotation_type: "multi_post", rotation_group_code: group.name)

    get edit_post_url(@post)
    assert_response :success

    assert_select "input[name=group_choice][value=existing][checked]"
    assert_select "select#post_rotation_group_code_existing option[value=?][selected]", group.name
  end

  test "joining an existing cycling group by name sets the post's rotation fields and updates the group immediately" do
    group = RotationGroup.create!(
      name: "東園エリア",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )

    patch post_url(@post), params: {
      post: { name: @post.name, required_count: @post.required_count, rotation_type: "multi_post", rotation_group_code: group.name }
    }

    @post.reload
    assert_equal "multi_post", @post.rotation_type
    assert_equal group.name, @post.rotation_group_code

    # 一括生成をやり直さなくても、グループ側にもその場で反映されていること
    assert_includes group.reload.posts, @post
  end

  test "joining a group with staff already assigned regenerates that group's schedule immediately" do
    other_post = Post.create!(name: "他のポスト", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園エリア")
    group = RotationGroup.create!(
      name: "東園エリア",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    group.post_ids = [ other_post.id ]
    group.staff_ids = [ staffs(:one).id, staffs(:two).id ]
    RotationScheduleGenerator.new(group).call
    assert group.schedule_slots.exists?

    # 自動配置画面や一括生成を経由せず、ポスト編集だけで完結させる
    patch post_url(@post), params: {
      post: { name: @post.name, required_count: @post.required_count, rotation_type: "multi_post", rotation_group_code: group.name }
    }

    group.reload
    assert group.schedule_slots.where(post_id: @post.id).exists?, "編集保存だけで、加入したポスト分の時間割も作られていること"
  end

  test "switching a post back to single_post removes it from its group immediately" do
    other_post = Post.create!(name: "他のポスト", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園エリア")
    group = RotationGroup.create!(
      name: "東園エリア",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    @post.update!(rotation_type: "multi_post", rotation_group_code: group.name)
    group.post_ids = [ @post.id, other_post.id ]
    group.staff_ids = [ staffs(:one).id, staffs(:two).id ]

    patch post_url(@post), params: {
      post: { name: @post.name, required_count: @post.required_count, rotation_type: "single_post", rotation_group_code: "" }
    }

    @post.reload
    assert_equal "single_post", @post.rotation_type
    assert @post.rotation_group_code.blank?
    # 他のポストが残っているのでグループ自体は消えず、このポストだけ外れていること
    group.reload
    assert_not_includes group.posts, @post
    assert_includes group.posts, other_post

    # 循環グループを抜けたポストは、単独グループとして一覧に出てくること
    solo_group = RotationGroup.find_by(name: @post.name)
    assert solo_group, "抜けたポストの単独グループが作られていること"
    assert_equal "single_post", solo_group.rotation_type
    assert_includes solo_group.posts, @post

    # ★ 元グループのスタッフを自動で引き継ぐと、同じスタッフが2つの
    # グループに所属して各グループが独立に時間割を生成するせいで、同じ
    # 時間帯に同じ人が別の配置場所へ二重配置される事故があったため、
    # 新しい単独グループはスタッフ未設定のまま(時間割も作られない)。
    # スタッフの割り当てはグループ編集画面から手動で行う必要がある。
    assert_empty solo_group.staffs
    assert_not solo_group.schedule_slots.exists?

    # 元グループ側にも、抜けたポストの分を除いて二重配置が発生していないこと
    all_slots = ScheduleSlot.where(staff_id: [ staffs(:one).id, staffs(:two).id ])
    double_booked = all_slots.group_by { |s| [ s.staff_id, s.start_time ] }.select { |_, slots| slots.size > 1 }
    assert_empty double_booked, "同じ時間帯に同じスタッフが複数の枠に配置されていないこと"
  end

  test "removing the last post from a cycling pattern keeps the (now empty) pattern instead of deleting it" do
    group = RotationGroup.create!(
      name: "東園エリア",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    @post.update!(rotation_type: "multi_post", rotation_group_code: group.name)
    group.post_ids = [ @post.id ]
    group_id = group.id

    patch post_url(@post), params: {
      post: { name: @post.name, required_count: @post.required_count, rotation_type: "single_post", rotation_group_code: "" }
    }

    # ★ 循環パターン(multi_post)は、他のパターンへ切り替えて今日は誰も
    # 使っていないだけで削除されると、交代時間や巡回順序などの設定ごと
    # 消えてしまい、同じパターンへ戻すたびに作り直しが必要になる。
    # パターン同士は独立しており、空になっても定義は残り続けること。
    assert RotationGroup.exists?(group_id), "空になった循環パターンは削除されず残り続けること"
    assert_empty RotationGroup.find(group_id).posts

    # 単独交代に戻ったポストは、別途その名前の専用グループで裏側管理される
    assert RotationGroup.exists?(name: @post.name)

    get rotation_groups_url
    assert_response :success
    assert_select "td strong", text: @post.name, count: 0
    # 空になった「東園エリア」自体は循環パターンとして一覧に残り続けること
    assert_select "td strong", text: "東園エリア"
  end
end
