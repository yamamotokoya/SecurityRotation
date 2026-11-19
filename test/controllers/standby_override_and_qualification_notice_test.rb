require "test_helper"

# 時間割の画面で、余った人の休憩のコマを ✎ から「待機」に変える。
# 資格の要る配置場所に資格者がいないコマの知らせは、責任者の画面にだけ出す(スタッフ向けの共有リンクには出さない)
class StandbyOverrideAndQualificationNoticeTest < ActionDispatch::IntegrationTest
  setup do
    @date = Date.current
    @group = RotationGroup.create!(name: "検証ゲート", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("09:00"), slot_duration_minutes: 30)
    @post = Post.create!(name: "資格ゲート", required_count: 1, rotation_type: "single_post")
    @group.posts << @post
    license = Qualification.create!(name: "施設警備2級")
    @post.post_qualification_requirements.create!(qualification: license, required_count: 1)
    @holder = Staff.create!(name: "山田").tap { |s| s.staff_qualifications.create!(qualification: license) }
    @plain = Staff.create!(name: "鈴木")
    @group.set_staffs_on!(@date, [ @holder.id, @plain.id ])
    RotationScheduleGenerator.new(@group, date: @date).call
  end

  def slot_of(staff, time) = @group.slots_on(@date).find_by!(staff:, start_time: Time.zone.parse(time))

  test "✎ の選択肢に「待機にする」があり、選ぶとそのコマが待機になり、作り直しても残る" do
    sign_in_as users(:one)
    get rotation_group_url(@group)
    assert_select "#rotation-board-#{@group.id} select[name=post_id] option[value=standby]", text: "待機にする"

    resting = @group.slots_on(@date).rest.first
    assert resting, "前提: 余った人のコマは休憩"
    patch set_staff_override_rotation_group_url(@group), params: { staff_id: resting.staff_id, start_time: resting.start_label, post_id: "standby" }

    assert_equal "#{resting.start_label}〜のコマを待機に変更しました。", flash[:notice]
    assert_nil flash[:alert]
    assert slot_of(resting.staff, resting.start_label).standby?

    # 交代時間などを変えて班を作り直しても、手動で決めた待機は残る(ほかの例外配置と同じ)
    RotationScheduleGenerator.new(@group, date: @date).call
    assert slot_of(resting.staff, resting.start_label).standby?

    get rotation_group_url(@group)
    assert_select "#rotation-board-#{@group.id} select[name=post_id] option[value=standby][selected]", text: "待機にする"
    assert_select "#rotation-board-#{@group.id} th[data-column-key='standby:standby']", text: "待機"
  end

  test "資格者がいないコマの知らせは時間割の画面に出て、共有リンクには出ない" do
    sign_in_as users(:one)
    get rotation_group_url(@group)
    # 資格者の休憩中のための知らせは、本当の不足(qual-status-short)より弱い見た目
    assert_select "#rotation-board-#{@group.id} .qual-status-resting", text: "08:30〜09:00 は資格者（山田さん）が休憩中のため、「資格ゲート」（必要な資格: 施設警備2級）に資格者がいません"
    assert_select "#rotation-board-#{@group.id} .qual-status-short", count: 0

    post share_link_path
    token = WorkDay.find_by!(date: @date).share_token
    sign_out
    get shared_schedule_path(token)
    assert_response :success
    assert_no_match "資格者がいません", response.body
  end

  test "✎ で送られた配置場所が、知らない値・ほかの現場の配置場所なら、例外配置を作らずに戻す" do
    other_site_post = Current.set(site: sites(:two)) { Post.create!(name: "現場2の門", rotation_type: "single_post") }
    other_org_post = Current.set(site: sites(:other)) { Post.create!(name: "別会社の門", rotation_type: "single_post") }
    sign_in_as users(:one)

    [ "abc", "12abc", "999999", other_site_post.id.to_s, other_org_post.id.to_s ].each do |value|
      patch set_staff_override_rotation_group_url(@group), params: { staff_id: @plain.id, start_time: "08:00", post_id: value }
      assert_equal "例外配置の指定が正しくありません。", flash[:alert], value
    end
    assert_empty ScheduleOverride.unscoped.where(staff: @plain), "例外配置は作られない"

    # 今の現場の配置場所なら通る
    patch set_staff_override_rotation_group_url(@group), params: { staff_id: @plain.id, start_time: "08:00", post_id: @post.id }
    assert_equal "08:00〜のコマを例外の配置場所に変更しました。", flash[:notice]
  end

  test "✎ で送られたスタッフがほかの会社の人なら、例外配置を作らずに戻す" do
    other_staff = Current.set(site: sites(:other)) { Staff.create!(name: "別会社の人") }
    sign_in_as users(:one)

    patch set_staff_override_rotation_group_url(@group), params: { staff_id: other_staff.id, start_time: "08:00", post_id: "standby" }
    assert_equal "例外配置の指定が正しくありません。", flash[:alert]
    assert_empty ScheduleOverride.unscoped.where(staff: other_staff)
  end

  test "経験者の知らせは時間割の画面に出て、共有リンクには出ない" do
    @post.update!(min_a_count: 1)
    sign_in_as users(:one)
    get rotation_group_url(@group)
    assert_select "#rotation-board-#{@group.id} .qual-status-resting", text: /「資格ゲート」（A以上 1名必要）に A以上の人がいません/

    post share_link_path
    token = WorkDay.find_by!(date: @date).share_token
    sign_out
    get shared_schedule_path(token)
    assert_response :success
    assert_no_match "A以上の人がいません", response.body
  end

  test "✎ の fill_original: \"1\" は埋める、\"0\" は空けたまま、無しは今までどおり(nil)で残し、ほかの値は受け付けない" do
    sign_in_as users(:one)
    override = -> { @group.overrides_on(@date).find_by(staff: @holder) }

    patch set_staff_override_rotation_group_url(@group), params: { staff_id: @holder.id, start_time: "08:00", post_id: "rest", fill_original: "0" }
    assert_equal false, override.().fill_original
    assert_match "元の配置場所には、この時間は誰も配置につきません。", flash[:notice]

    patch set_staff_override_rotation_group_url(@group), params: { staff_id: @holder.id, start_time: "08:00", post_id: "rest", fill_original: "1" }
    assert_equal true, override.().fill_original
    assert_match "元の配置場所には、誰かが代わりに配置につきます（入れる人がいるとき）。", flash[:notice]

    patch set_staff_override_rotation_group_url(@group), params: { staff_id: @holder.id, start_time: "08:00", post_id: "rest" }
    assert_equal true, override.().fill_original, "送られなければ、前に決めた値を残す"

    patch set_staff_override_rotation_group_url(@group), params: { staff_id: @holder.id, start_time: "08:00", post_id: "rest", fill_original: "2" }
    assert_equal "例外配置の指定が正しくありません。", flash[:alert]
    assert_equal true, override.().fill_original, "知らない値では変えない"

    # ほかの現場の配置場所・ほかの会社のスタッフは、fill_original があっても受け付けない
    other_post = Current.set(site: sites(:two)) { Post.create!(name: "現場2の門", rotation_type: "single_post") }
    other_staff = Current.set(site: sites(:other)) { Staff.create!(name: "別会社の人") }
    patch set_staff_override_rotation_group_url(@group), params: { staff_id: @plain.id, start_time: "08:00", post_id: other_post.id, fill_original: "0" }
    assert_equal "例外配置の指定が正しくありません。", flash[:alert]
    patch set_staff_override_rotation_group_url(@group), params: { staff_id: other_staff.id, start_time: "08:00", post_id: "rest", fill_original: "1" }
    assert_equal "例外配置の指定が正しくありません。", flash[:alert]
    assert_empty ScheduleOverride.unscoped.where(staff: [ @plain, other_staff ])

    # 通常に戻す(例外を消す)
    patch set_staff_override_rotation_group_url(@group), params: { staff_id: @holder.id, start_time: "08:00", post_id: "" }
    assert_nil override.()
  end

  test "休憩の例外を「空けたまま」で入れ、パラメータ無しで待機に選び直しても、空けたままが残る" do
    sign_in_as users(:one)
    patch set_staff_override_rotation_group_url(@group), params: { staff_id: @holder.id, start_time: "08:00", post_id: "rest", fill_original: "0" }
    patch set_staff_override_rotation_group_url(@group), params: { staff_id: @holder.id, start_time: "08:00", post_id: "standby" }

    override = @group.overrides_on(@date).find_by!(staff: @holder)
    assert override.standby?
    assert_equal false, override.fill_original
    assert_equal "08:00〜のコマを待機に変更しました。", flash[:notice], "送られなかったときは、埋めるかどうかの一言を付けない"

    # 新しい例外は、送られなければ今までどおり(nil)
    patch set_staff_override_rotation_group_url(@group), params: { staff_id: @plain.id, start_time: "08:30", post_id: "rest" }
    assert_nil @group.overrides_on(@date).find_by!(staff: @plain).fill_original
  end
end
