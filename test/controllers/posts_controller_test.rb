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

  # 2026-12-11 使い始めた人が、次の日に配置場所が全部「不要」に戻り、毎日スイッチを押し直していた
  test "新しく作る配置場所は「基本の配置場所」にチェックが入った状態で出る。外して作れば基本にならない" do
    get new_post_url
    assert_select "input[type=checkbox][name='post[base_post]'][checked]"

    post posts_url, params: { post: { name: "使う日だけの窓口", required_count: 1, rotation_type: "single_post", base_post: "0" } }
    assert_not Post.find_by!(name: "使う日だけの窓口").base_post?
    post posts_url, params: { post: { name: "毎日の正門", required_count: 1, rotation_type: "single_post", base_post: "1" } }
    assert Post.find_by!(name: "毎日の正門").base_post?
  end

  test "基本にして作った配置場所は、次の日に開いても「必要」で始まる" do
    post posts_url, params: { post: { name: "毎日の正門", required_count: 1, rotation_type: "single_post", base_post: "1" } }
    gate = Post.find_by!(name: "毎日の正門")
    Current.set(site: sites(:one)) { assert_includes Post.active_on(Date.current + 1).ids, gate.id }
  end

  test "前からある配置場所の基本の印は、編集画面を開いても変わらない" do
    @post.update_column(:base_post, false)
    get edit_post_url(@post)
    assert_select "input[type=checkbox][name='post[base_post]'][checked]", count: 0
  end

  test "should create post" do
    assert_difference("Post.count") do
      post posts_url, params: { post: { important: "1", min_a_count: 1, name: @post.name, notes: @post.notes, required_count: @post.required_count, rotation_type: @post.rotation_type } }
    end
    created = Post.order(:id).last
    assert created.important?
    assert_equal 1, created.min_a_count

    # ★ 修正: 作成・更新後は詳細画面ではなく配置場所一覧へ戻る仕様に
    # なっているため、scaffold 時代の期待値(post_url)から合わせる
    assert_redirected_to manage_posts_url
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
    patch post_url(@post), params: { post: { important: "0", min_a_count: 0, name: @post.name, notes: @post.notes, required_count: @post.required_count, rotation_type: @post.rotation_type } }
    assert_redirected_to manage_posts_url
  end

  test "配置場所の編集で、重要の印とA以上の人数を付けられる" do
    get edit_post_url(@post)
    assert_select "input[type=checkbox][name='post[important]']"
    assert_select "input[type=number][name='post[min_a_count]']"
    assert_no_match "目標", response.body

    patch post_url(@post), params: { post: { name: @post.name, required_count: 2, important: "1", min_a_count: 2 } }
    assert_redirected_to manage_posts_url
    assert_equal [ true, 2 ], @post.reload.then { |p| [ p.important?, p.min_a_count ] }

    get manage_posts_url
    assert_select "#post_#{@post.id} .manage-condition", text: "重要・A以上2人"
  end

  test "配置場所の登録で「必要な時間」を決められ、空にすると一日中に戻る。例外専用の選択は出さない" do
    get edit_post_url(@post)
    assert_select "input[type=time][name=?]", "post[need_start]"
    assert_select "input[type=time][name=?]", "post[need_end]"
    assert_select "input[name=?]", "post[exception_only]", 0
    assert_no_match "例外専用", response.body

    patch post_url(@post), params: { post: { name: @post.name, need_start: "11:00", need_end: "14:00" } }
    assert_equal "11:00〜14:00", @post.reload.need_label

    patch post_url(@post), params: { post: { name: @post.name, need_start: "11:00", need_end: "" } }
    assert_response :unprocessable_content
    assert_match "両方入れてください", response.body
    assert_equal "11:00〜14:00", @post.reload.need_label, "片方だけなら保存しない"

    patch post_url(@post), params: { post: { name: @post.name, need_start: "", need_end: "" } }
    assert @post.reload.all_day?
  end

  test "交代なしの配置の登録で「休憩の時間」を決められる" do
    get edit_post_url(@post)
    assert_select "input[type=time][name=?]", "post[break_start]"
    assert_select "input[type=time][name=?]", "post[break_end]"

    patch post_url(@post), params: { post: { name: @post.name, rotation_type: "fixed", break_start: "12:00", break_end: "13:00" } }
    assert_equal "12:00〜13:00", @post.reload.break_label
    get post_url(@post)
    assert_select "td", text: "12:00〜13:00"
  end

  test "A以上の人数は、必要人数より多くできない" do
    patch post_url(@post), params: { post: { name: @post.name, required_count: 1, min_a_count: 2 } }
    assert_response :unprocessable_content
    assert_includes response.body, "必要人数（1名）までにしてください"
    assert_equal 0, @post.reload.min_a_count
  end

  test "should destroy post" do
    assert_difference("Post.count", -1) do
      delete post_url(@post)
    end

    assert_redirected_to manage_posts_url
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
    assert_redirected_to manage_posts_url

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
    assert_redirected_to manage_posts_url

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
    assert_redirected_to manage_posts_url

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

  test "配置場所の画面で選べる型は交代ありの配置と交代なしの配置だけで、循環グループの欄は無い" do
    get new_post_url
    assert_response :success

    assert_select "input[name=?][value=single_post][checked]", "post[rotation_type]"
    assert_select "input[name=?][value=fixed]", "post[rotation_type]"
    assert_select "input[name=?][value=multi_post]", "post[rotation_type]", count: 0
    assert_select "[name=?]", "post[rotation_group_code]", count: 0
    assert_select "a[href=?]", rotation_groups_path
  end

  test "配置場所の画面から循環グループの型やグループ名を送っても変わらない" do
    patch post_url(@post), params: { post: { name: @post.name, rotation_type: "multi_post", rotation_group_code: "勝手なグループ" } }

    @post.reload
    assert_equal "single_post", @post.rotation_type
    assert_nil @post.rotation_group_code
    assert_not RotationGroup.exists?(name: "勝手なグループ")
  end

  test "循環グループに入っている配置場所を編集しても、グループから外れず、編集画面にはグループへの案内が出る" do
    other = Post.create!(name: "他のポスト", rotation_type: "multi_post", rotation_group_code: "東園エリア")
    @post.update!(rotation_type: "multi_post", rotation_group_code: "東園エリア")
    group = RotationGroup.for_post!(@post)
    RotationGroup.for_post!(other)

    get edit_post_url(@post)
    assert_select ".cycle-member-note a[href=?]", edit_rotation_group_path(group)
    assert_select "input[name=?]", "post[rotation_type]", count: 0

    patch post_url(@post), params: { post: { name: @post.name, required_count: 2 } }

    @post.reload
    assert_equal 2, @post.required_count
    assert_equal "東園エリア", @post.rotation_group_code
    assert_includes group.reload.posts, @post
  end

  test "配置場所の一覧には、班をまたぐ休憩回しの設定を出さない(班の画面へ移した)" do
    get posts_url
    assert_select "#relief-mode", count: 0
    assert_no_match "班をまたぐ休憩回し", response.body
  end

  test "配置場所の編集で、スタッフ向けの説明を書いて保存でき、詳細にも出る" do
    get edit_post_url(@post)
    assert_select "label", text: "スタッフ向けの説明"
    assert_select "textarea[name='post[staff_guide]'][maxlength='500']"
    assert_match "共有リンクを知っている人は誰でも読めます。暗証番号や鍵の場所など、外に出て困ることは書かないでください。", response.body

    patch post_url(@post), params: { post: { staff_guide: "入口で入館証を確認。\r\n無線は2ch" } }
    assert_redirected_to manage_posts_url
    assert_equal "入口で入館証を確認。\n無線は2ch", @post.reload.staff_guide

    get post_url(@post)
    assert_select ".post-guide-text", text: /入口で入館証を確認。/
    assert_select ".post-guide-text br", 1
  end

  test "スタッフ向けの説明が長すぎると、日本語で知らせて保存しない" do
    patch post_url(@post), params: { post: { staff_guide: "あ" * 501 } }
    assert_response :unprocessable_entity
    assert_match "スタッフ向けの説明は500字までにしてください", response.body
    assert_nil @post.reload.staff_guide
  end

  test "更新のあとの戻り先に外のサイトや javascript: を渡しても、配置場所の登録・編集へ戻す" do
    [ "https://evil.example.com/", "//evil.example.com/", "javascript:alert(1)" ].each do |bad|
      patch post_url(@post), params: { post: { name: @post.name }, return_to: bad }
      assert_redirected_to manage_posts_url, bad
    end
    patch post_url(@post), params: { post: { name: @post.name }, return_to: "/rotation_groups" }
    assert_redirected_to "/rotation_groups"
  end
end
