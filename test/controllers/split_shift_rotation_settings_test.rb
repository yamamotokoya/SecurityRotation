require "test_helper"

# 勤務ごとのローテーション設定の画面(作り手の決め 2026-12-17)。
# 設定の画面(ローテーション・配置場所・勤務の分け方)は勤務のタブを使わず、1画面に勤務ごとの欄を並べる
class SplitShiftRotationSettingsTest < ActionDispatch::IntegrationTest
  setup do
    @site = sites(:one)
    @site.update!(start_time: Time.zone.parse("09:30"), end_time: Time.zone.parse("20:00"))
    Current.set(site: @site) do
      @early = SiteShift.create!(site: @site, start_time: Time.zone.parse("09:30"), end_time: Time.zone.parse("15:00"), position: 0)
      @late = SiteShift.create!(site: @site, start_time: Time.zone.parse("15:00"), end_time: Time.zone.parse("20:00"), position: 1)
      @gate = Post.create!(name: "設定試し正門", required_count: 1, rotation_type: "single_post")
      @east = Post.create!(name: "設定試し東口", required_count: 1, rotation_type: "single_post")
      @close = Post.create!(name: "設定試し閉館", required_count: 1, rotation_type: "single_post")
    end
    sign_in_as users(:one)
  end

  def rows(name = "設定試し回り") = RotationGroup.unscoped.where(site_id: @site.id, name:).to_a

  def copy_of(shift, name = "設定試し回り") = rows(name).find { |group| group.site_shift_id == shift.id }

  def origin(name = "設定試し回り") = rows(name).find { |group| group.site_shift_id.nil? }

  # 早番30分・遅番40分、早番は正門・東口、遅番は正門・東口・閉館で回るローテーションを画面から作る
  def make_rotation!
    post rotation_groups_path, params: {
      rotation_group: { name: "設定試し回り", base_rotation: "0" },
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "40", post_ids: [ @gate.id, @east.id, @close.id ] }
      }
    }
    assert_redirected_to rotation_groups_path
  end

  def remembered_shift = session[ShiftScoped::SESSION_KEY]&.dig(@site.id.to_s)

  test "勤務ごとの欄で作ると、写しごとに交代の間隔、配置場所ごとに必要な勤務が入る" do
    make_rotation!
    assert_equal "ローテーション「設定試し回り」を作りました。", flash[:notice]
    assert_equal 30, copy_of(@early).slot_duration_minutes
    assert_equal 40, copy_of(@late).slot_duration_minutes
    assert_equal 30, origin.slot_duration_minutes
    assert_equal [ @early.id, @late.id ], @gate.reload.shift_ids
    assert_equal [ @late.id ], @close.reload.shift_ids
    assert_equal "設定試し回り", @close.rotation_group_code
  end

  test "一覧はタブなしで同じ名前を1行にまとめ、勤務ごとの時刻・交代の間隔と、一部の勤務だけの配置場所を出す" do
    make_rotation!
    get rotation_groups_path
    assert_response :success
    assert_select "tbody tr", count: 1 + RotationGroup.unscoped.where(site_id: @site.id, site_shift_id: nil, rotation_type: "multi_post").where.not(name: "設定試し回り").count
    assert_select "td[data-label='時間設定']", text: /09:30〜20:00/
    assert_select ".group-shift-hours", text: "早番 09:30〜15:00 30分ごと"
    assert_select ".group-shift-hours", text: "遅番 15:00〜20:00 40分ごと"
    assert_select ".group-shift-posts", text: "遅番だけ: 設定試し閉館"
  end

  test "編集の画面は全部の勤務の欄を出し、2つ目の欄に［早番と同じにする］を出す" do
    make_rotation!
    get edit_rotation_group_path(copy_of(@late))
    assert_response :success
    assert_select ".shift-card", count: 2
    assert_select "#shift-card-#{@early.id} h3", text: /早番/
    assert_select "#shift-card-#{@late.id} .shift-copy-button", text: "早番と同じにする"
    assert_select "#shift-card-#{@early.id} .shift-copy-button", count: 0
    assert_select "input[name='shifts[#{@late.id}][slot_duration_minutes]'][value='40']"
    assert_select "input#shift_#{@early.id}_post_#{@close.id}:not([checked])"
    assert_select "input#shift_#{@late.id}_post_#{@close.id}[checked]"
    assert_select "#shift-card-#{@late.id} a[href*='shift=#{@late.id}']", text: "遅番のローテーション順を変える"
    # 編集はいつも元へ送る(写しを開いても、早番の間隔を遅番に書かない)
    assert_select "form.shift-cycle-form[action=?]", rotation_group_path(origin)
  end

  test "設定の画面を開いても、配置の画面の勤務のタブは変わらない" do
    make_rotation!
    get rotation_path(shift: @early.id)
    assert_equal @early.id, remembered_shift

    get edit_rotation_group_path(copy_of(@late))
    get edit_sequence_rotation_group_path(copy_of(@late), shift: @late.id)
    get rotation_groups_path(shift: @late.id)
    assert_equal @early.id, remembered_shift
  end

  test "遅番の交代の間隔だけ変えると、遅番の写しだけ変わる" do
    make_rotation!
    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り", base_rotation: "0" },
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "45", post_ids: [ @gate.id, @east.id, @close.id ] }
      }
    }
    assert_redirected_to rotation_groups_path
    assert_equal "ローテーション「設定試し回り」を更新しました。", flash[:notice]
    assert_equal 30, copy_of(@early).slot_duration_minutes
    assert_equal 45, copy_of(@late).slot_duration_minutes
  end

  test "早番の欄で閉館を足すと、閉館は全部の勤務で使う。どの勤務でも外すと交代ありの配置に戻る" do
    make_rotation!
    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り" },
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id, @close.id ] },
        @late.id.to_s => { slot_duration_minutes: "40", post_ids: [ @gate.id, @east.id, @close.id ] }
      }
    }
    assert_equal [ @early.id, @late.id ], @close.reload.shift_ids
    assert_equal 0, PostSiteShift.unscoped.where(post_id: @close.id).count

    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り" },
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "40", post_ids: [ @gate.id, @east.id ] }
      }
    }
    assert_equal "single_post", @close.reload.rotation_type
  end

  test "交代の間隔が短すぎる勤務があると保存せず、勤務の名前で知らせる" do
    make_rotation!
    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り" },
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "2", post_ids: [ @gate.id, @east.id ] }
      }
    }
    assert_response :unprocessable_entity
    assert_match "遅番の交代の間隔は5分以上にしてください", response.body
    assert_equal 40, copy_of(@late).slot_duration_minutes
    assert_equal [ @late.id ], @close.reload.shift_ids
  end

  test "保存すると、時間割のある勤務のうち変わった勤務だけ作り直して知らせる" do
    make_rotation!
    staff = Staff.create!(name: "設定試し太郎", employee_number: "split-setting-1")
    [ @gate, @east, @close ].each { |post| post.post_activations.create!(active_date: Date.current) }
    [ @early, @late ].each do |shift|
      Current.set(site: @site, site_shift: shift) do
        group = RotationGroup.find_by!(name: "設定試し回り")
        group.set_staffs_on!(Date.current, [ staff.id ])
        assert RotationScheduleGenerator.new(group).call
      end
    end
    early_slot_ids = copy_of(@early).slots_on(Date.current).ids

    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り" },
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "60", post_ids: [ @gate.id, @east.id, @close.id ] }
      }
    }
    assert_equal "ローテーション「設定試し回り」を更新し、遅番の時間割に反映しました。", flash[:notice]
    assert_equal early_slot_ids.sort, copy_of(@early).slots_on(Date.current).ids.sort
  end

  test "［早番と同じにする］は、遅番の交代の間隔・ローテーション順を早番にそろえる" do
    make_rotation!
    early = copy_of(@early)
    early.update!(rotation_sequence: [ { "type" => "post", "post_id" => @east.id }, { "type" => "rest" }, { "type" => "post", "post_id" => @gate.id } ].to_json)
    post copy_shift_rotation_group_path(origin, shift: @late.id)
    assert_redirected_to edit_rotation_group_path(origin, shift: @late.id)
    assert_equal "遅番の交代の間隔・ローテーション順・コマごとの交代時間を早番と同じにしました。", flash[:notice]
    assert_equal 30, copy_of(@late).slot_duration_minutes
    assert_equal early.rotation_sequence, copy_of(@late).rotation_sequence
  end

  test "［早番と同じにする］は、最初の勤務・ほかの現場の勤務を写す先にしない" do
    make_rotation!
    other_shift = Current.set(site: sites(:other)) do
      SiteShift.create!(site: sites(:other), start_time: Time.zone.parse("09:00"), end_time: Time.zone.parse("12:00"), position: 0)
    end
    [ @early.id, other_shift.id ].each do |shift_id|
      post copy_shift_rotation_group_path(origin, shift: shift_id)
      assert_equal "写す先の勤務が見つかりません。", flash[:alert]
    end
    assert_equal 40, copy_of(@late).slot_duration_minutes
  end

  test "ローテーション順は勤務を指定して開き、見出しに勤務を出し、その勤務の写しだけ変える" do
    make_rotation!
    get edit_sequence_rotation_group_path(origin, shift: @late.id)
    assert_response :success
    assert_select "h1 .sequence-shift-name", text: "遅番 15:00〜20:00"
    assert_select "a.sequence-shift-link", text: "早番のローテーション順"
    assert_select "form[action=?]", update_sequence_rotation_group_path(copy_of(@late), shift: @late.id)

    patch update_sequence_rotation_group_path(copy_of(@late), shift: @late.id),
          params: { sequence_items: [ "post_#{@close.id}", "rest", "post_#{@gate.id}", "post_#{@east.id}" ] }
    assert_equal "遅番のローテーション順を更新しました。", flash[:notice]
    assert_equal @close.id, copy_of(@late).sequence_items.first["post_id"]
    assert_nil copy_of(@early).rotation_sequence
  end

  test "時間割の画面のローテーション順のリンクは、その勤務を指定して開く" do
    make_rotation!
    [ @gate, @east, @close ].each { |post| post.post_activations.create!(active_date: Date.current) }
    staff = Staff.create!(name: "設定試し次郎", employee_number: "split-setting-2")
    Current.set(site: @site, site_shift: @late) do
      group = RotationGroup.find_by!(name: "設定試し回り")
      group.set_staffs_on!(Date.current, [ staff.id ])
      RotationScheduleGenerator.new(group).call
    end
    get board_rotation_groups_path(shift: @late.id)
    assert_response :success
    assert_select "a[href=?]", edit_sequence_rotation_group_path(copy_of(@late), shift: @late.id, return_to: board_rotation_groups_path(view: "person"))
  end

  test "ほかの現場のローテーションは開けない" do
    other = Current.set(site: sites(:other)) do
      RotationGroup.unscoped.create!(site: sites(:other), name: "よその回り", rotation_type: "multi_post",
                                     start_time: "09:00", end_time: "17:00", slot_duration_minutes: 30)
    end
    get edit_rotation_group_path(other)
    assert_response :not_found
    post copy_shift_rotation_group_path(other, shift: @late.id)
    assert_response :not_found
  end

  # ---- 配置場所の「必要な勤務」 ----

  test "配置場所の画面は、勤務を分けた現場だけ必要な勤務を出し、初めは全部にチェックを付ける" do
    get new_post_path
    assert_select "input[name='post[site_shift_ids][]'][value='#{@early.id}'][checked]"
    assert_select "input[name='post[site_shift_ids][]'][value='#{@late.id}'][checked]"
    assert_select ".post-shift-choice .form-help", text: "チェックを外した勤務では、この配置場所に人を配置しません。"
  end

  test "配置場所の必要な勤務を保存できる。全部外すと止めて理由を出す" do
    patch post_path(@close), params: { post: { name: "設定試し閉館", site_shift_ids: [ "", @late.id ] } }
    assert_redirected_to manage_posts_path
    assert_equal [ @late.id ], @close.reload.shift_ids

    patch post_path(@close), params: { post: { name: "閉館の名前を変える", site_shift_ids: [ "" ] } }
    assert_response :unprocessable_entity
    assert_match "必要な勤務を1つ以上選んでください", response.body
    assert_equal "設定試し閉館", @close.reload.name
    assert_equal [ @late.id ], @close.shift_ids
  end

  test "配置場所の必要な勤務に、ほかの現場の勤務は入れられない" do
    other_shift = Current.set(site: sites(:other)) do
      SiteShift.create!(site: sites(:other), start_time: Time.zone.parse("09:00"), end_time: Time.zone.parse("12:00"), position: 0)
    end
    patch post_path(@close), params: { post: { name: "設定試し閉館", site_shift_ids: [ @late.id, other_shift.id ] } }
    assert_response :unprocessable_entity
    assert_equal [ @early.id, @late.id ], @close.reload.shift_ids
  end

  test "配置場所を新しく作るときも、必要な勤務を保存する" do
    post posts_path, params: { post: { name: "設定試し夜間口", required_count: 1, rotation_type: "single_post", min_a_count: 0, site_shift_ids: [ @early.id ] } }
    assert_redirected_to manage_posts_path
    created = Post.find_by!(name: "設定試し夜間口")
    assert_equal [ @early.id ], created.shift_ids
  end

  # ---- 勤務の分け方: 勤務を消すときの知らせ ----

  test "勤務を消すと、その勤務だけの配置場所が全部の勤務で使うようになると知らせる" do
    Current.set(site: @site) do
      @middle = SiteShift.create!(site: @site, start_time: Time.zone.parse("12:00"), end_time: Time.zone.parse("17:00"), position: 2)
      assert @close.set_shifts!([ @late.id ])
    end
    rows = [ @early, @late, @middle ].each_with_index.to_h do |shift, index|
      [ index.to_s, { id: shift.id, start_time: shift.start_time.strftime("%H:%M"), end_time: shift.end_time.strftime("%H:%M"),
                      auto_name: "1", _destroy: shift == @late ? "1" : "0" } ]
    end
    patch site_shifts_path(@site), params: { site: { split: "1", site_shifts_attributes: rows } }
    assert_match "遅番だけの配置場所「設定試し閉館」は、全部の勤務で使うようになります。", flash[:notice]
    assert_equal 0, PostSiteShift.unscoped.where(post_id: @close.id).count
  end

  test "勤務を分けない形に戻すと、勤務を決めていた配置場所は1日を通して使うと知らせる" do
    Current.set(site: @site) { assert @close.set_shifts!([ @late.id ]) }
    patch site_shifts_path(@site), params: { site: { split: "0" } }
    assert_match "遅番だけの配置場所「設定試し閉館」は、1日を通して使うようになります。", flash[:notice]
  end

  # ---- レビューの指摘(2026-12-17) ----

  def schedule_both_shifts!
    staff = Staff.create!(name: "設定試し次郎", employee_number: "split-setting-2")
    [ @gate, @east, @close ].each { |post| post.post_activations.create!(active_date: Date.current) }
    [ @early, @late ].each do |shift|
      Current.set(site: @site, site_shift: shift) do
        group = RotationGroup.find_by!(name: "設定試し回り")
        group.set_staffs_on!(Date.current, [ staff.id ])
        assert RotationScheduleGenerator.new(group).call
      end
    end
  end

  test "画面から「分けない」に戻すと、最初の勤務(早番)の交代の間隔が残る" do
    make_rotation!
    patch site_shifts_path(@site), params: { site: { split: "0" } }
    assert_equal 30, origin.slot_duration_minutes
    assert_empty rows.select(&:site_shift_id)
  end

  test "遅番で回る配置場所を全部外すと、遅番ではこのローテーションを使わず、遅番の古いコマを消す(失敗と出さない)" do
    make_rotation!
    schedule_both_shifts!
    assert copy_of(@late).slots_on(Date.current).exists?

    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り" },
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "40", post_ids: [ "" ] }
      }
    }
    assert_redirected_to rotation_groups_path
    assert_nil flash[:alert]
    assert_not copy_of(@late).slots_on(Date.current).exists?
    assert copy_of(@early).slots_on(Date.current).exists?
    assert_equal [ @early.id ], @gate.reload.shift_ids
  end

  test "ある勤務で回る配置場所を1カ所だけにすると保存せず、2カ所以上か全部外すよう知らせる" do
    make_rotation!
    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り" },
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "40", post_ids: [ @gate.id ] }
      }
    }
    assert_response :unprocessable_entity
    assert_match "遅番は配置場所を2カ所以上選ぶか、全部外してください", response.body
    assert_equal [ @late.id ], @close.reload.shift_ids
  end

  test "編集を開いたあとに足された勤務は、欄が送られてこなければ、その勤務の必要な勤務を変えない" do
    make_rotation!
    evening = Current.set(site: @site) { SiteShift.create!(site: @site, start_time: Time.zone.parse("17:00"), end_time: Time.zone.parse("20:00"), position: 2) }
    assert_includes @gate.reload.shift_ids, evening.id

    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り" },
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "40", post_ids: [ @gate.id, @east.id, @close.id ] }
      }
    }
    assert_redirected_to rotation_groups_path
    assert_includes @gate.reload.shift_ids, evening.id
    assert_includes @east.reload.shift_ids, evening.id
  end

  test "勤務ごとのローテーション順の画面と編集の画面の並びには、その勤務で使う配置場所だけを出す" do
    make_rotation!
    get edit_sequence_rotation_group_path(origin, shift: @early.id)
    assert_select "input[name='sequence_items[]'][value='post_#{@close.id}']", count: 0
    assert_select "input[name='sequence_items[]'][value='post_#{@gate.id}']"
    get edit_rotation_group_path(origin)
    assert_select "#shift-card-#{@early.id} .shift-sequence-summary", text: /設定試し閉館/, count: 0
    assert_select "#shift-card-#{@late.id} .shift-sequence-summary", text: /設定試し閉館/
  end

  test "［早番と同じにする］の知らせは、写したもの(交代の間隔・ローテーション順・コマごとの交代時間)を書く" do
    make_rotation!
    post copy_shift_rotation_group_path(origin, shift: @late.id)
    assert_equal "遅番の交代の間隔・ローテーション順・コマごとの交代時間を早番と同じにしました。", flash[:notice]
  end

  test "どの勤務でも選ばずにローテーションから外した配置場所は、必要な勤務の決まりを消して全部の勤務に戻す" do
    make_rotation!
    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り" },
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "40", post_ids: [ @gate.id, @east.id ] }
      }
    }
    assert_equal "single_post", @close.reload.rotation_type
    assert_equal 0, PostSiteShift.unscoped.where(post_id: @close.id).count
  end

  test "ローテーション順の画面を開いただけでは、写しを作らない" do
    make_rotation!
    evening = Current.set(site: @site) { SiteShift.create!(site: @site, start_time: Time.zone.parse("17:00"), end_time: Time.zone.parse("20:00"), position: 2) }
    get edit_sequence_rotation_group_path(origin, shift: evening.id)
    assert_response :success
    assert_nil copy_of(evening)
  end

  # ---- 分けていない現場は今のまま ----

  test "分けていない現場は、ローテーションの編集・配置場所の画面が今のまま" do
    SiteShift.unscoped.where(site_id: @site.id).delete_all
    group = Current.set(site: @site) do
      [ @gate, @east ].each { |post| post.update!(rotation_type: "multi_post", rotation_group_code: "分けない回り") }
      RotationGroup.for_post!(@gate).tap { RotationGroup.for_post!(@east) }
    end
    get edit_rotation_group_path(group)
    assert_select ".shift-card", count: 0
    assert_select "input[name='rotation_group[slot_duration_minutes]']"
    assert_select "input[name='rotation_group[start_time]']"
    get edit_post_path(@gate)
    assert_select "input[name='post[site_shift_ids][]']", count: 0
    get rotation_groups_path
    assert_select "a", text: "ローテーション順"
  end

  # 勤務ごとの欄を、画面の中だけのタブで切り替える(2026-12-17)。タブは Stimulus で見せ、フォームは1つのまま
  test "編集の画面に勤務のタブを出し、最初の勤務と違う勤務に印を付ける。開くタブは ?shift= ・開いた写しの勤務で決まる" do
    make_rotation!
    get edit_rotation_group_path(origin)
    assert_response :success
    assert_select "form.shift-cycle-form[data-controller='shift-tabs'][data-shift-tabs-open-value='#{@early.id}']"
    assert_select ".shift-edit-tabs[role='tablist'][hidden]" do
      assert_select "button.shift-edit-tab[type='button'][role='tab']", count: 2
      assert_select "#shift-tab-#{@early.id}[aria-controls='shift-card-#{@early.id}']", text: /早番\s*09:30〜15:00/
      assert_select "#shift-tab-#{@early.id} .shift-edit-tab-mark", count: 0
      # 遅番は交代の間隔も配置場所も違う
      assert_select "#shift-tab-#{@late.id} .shift-edit-tab-mark:not([hidden])", text: "早番と違う"
    end
    # 各勤務の欄に［早番と同じにする］・ローテーション順のリンク(戻ったらその勤務のタブ)
    assert_select "#shift-card-#{@late.id}[data-shift-tabs-target='panel'] .shift-copy-button", text: "早番と同じにする"
    assert_select "#shift-card-#{@late.id} a[href*='shift%3D#{@late.id}']", text: "遅番のローテーション順を変える"

    get edit_rotation_group_path(origin, shift: @late.id)
    assert_select "form.shift-cycle-form[data-shift-tabs-open-value='#{@late.id}']"
    # 時間割の画面から遅番の写しを開いたときも遅番
    get edit_rotation_group_path(copy_of(@late))
    assert_select "form.shift-cycle-form[data-shift-tabs-open-value='#{@late.id}']"
  end

  test "同じ値の勤務には印を出さない(隠しておき、画面で変えると Stimulus が出す)" do
    make_rotation!
    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り" },
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] }
      }
    }
    get edit_rotation_group_path(origin)
    assert_select "#shift-tab-#{@late.id} .shift-edit-tab-mark[hidden]"
  end

  test "見えていない勤務の欄も1つのフォームで送り、全部の勤務を保存する。開いていたタブは open_shift で覚えるだけ" do
    make_rotation!
    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り" },
      open_shift: @late.id.to_s,
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "25", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "50", post_ids: [ @gate.id, @east.id, @close.id ] }
      }
    }
    assert_redirected_to rotation_groups_path
    assert_equal 25, copy_of(@early).slot_duration_minutes
    assert_equal 50, copy_of(@late).slot_duration_minutes
    assert_nil remembered_shift
  end

  test "保存できずに戻ったときは、直す所のある勤務のタブを開く。無ければ開いていたタブ" do
    make_rotation!
    patch rotation_group_path(origin), params: {
      rotation_group: { name: "設定試し回り" },
      open_shift: @early.id.to_s,
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "40", post_ids: [ @gate.id ] }
      }
    }
    assert_response :unprocessable_entity
    assert_select "form.shift-cycle-form[data-shift-tabs-open-value='#{@late.id}']"
    assert_select "#shift-tab-#{@late.id} .shift-edit-tab-error", text: "直す所あり"
    assert_select "#shift-tab-#{@early.id} .shift-edit-tab-error", count: 0
    # 送った値のまま出し直す
    assert_select "input#shift_#{@late.id}_post_#{@east.id}:not([checked])"

    patch rotation_group_path(origin), params: {
      rotation_group: { name: "" },
      open_shift: @late.id.to_s,
      shifts: {
        @early.id.to_s => { slot_duration_minutes: "30", post_ids: [ @gate.id, @east.id ] },
        @late.id.to_s => { slot_duration_minutes: "40", post_ids: [ @gate.id, @east.id ] }
      }
    }
    assert_response :unprocessable_entity
    assert_select "form.shift-cycle-form[data-shift-tabs-open-value='#{@late.id}']"
    assert_select ".shift-edit-tab-error", count: 0
  end

  test "作る画面も勤務のタブを出す" do
    get new_rotation_group_path
    assert_response :success
    assert_select "button.shift-edit-tab", count: 2
    assert_select "form.shift-cycle-form[data-shift-tabs-open-value='#{@early.id}']"
    assert_select ".shift-copy-button", count: 0
  end
end
