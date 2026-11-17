require "test_helper"

# 登録なしで触れる見本(DemoSite の先頭)の中身と、作る・消す
class DemoSiteTest < ActiveSupport::TestCase
  setup do
    @date = Date.current
    @user = DemoSite.create!(date: @date)
    @organization = @user.organization
    @site = @organization.sites.first
  end

  teardown { Current.reset }

  def in_demo(&) = Current.set(site: @site, tenant_required: true, &)

  def staff_named(name) = Staff.find_by!(name:)

  # 自動配置の画面の「自動で配置する」→「この配置で時間割を作る」と同じ流れ
  def allocate_and_generate
    staffs = Staff.attending_on(@date).order(:id).to_a
    posts = Post.for_rotation.active_on(@date).order(:id).to_a
    result = StaffAllocator.new(posts:, staffs:, date: @date).call
    assignments, unassigned, standby, = RestForecast.balance(posts, staffs, result.assignments,
                                                             unassigned: result.unassigned.map(&:id), date: @date)
    WorkDay.for(@date).update!(assignments:, unassigned_staff_ids: unassigned, standby_groups: standby)
    results = RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments:, standby:)
    [ assignments, results ]
  end

  test "見本の会社・現場・ログインできる人ができ、本物の会社とは見分けられる" do
    assert @organization.demo?
    assert @organization.personal?
    assert_nil @organization.trial_ends_at, "試用の終わる日を持たない(申し込みの数・試用の案内メールに入らない)"
    assert_in_delta Organization::DEMO_HOURS.hours.from_now, @organization.demo_expires_at, 5
    assert_nil @organization.attendance_limit, "見本は出勤の人数の上限なし"
    assert_not @organization.free_tier?
    assert @user.admin?
    assert @user.email_address.end_with?("@demo.invalid")
    assert @user.email_verified?
    assert @user.onboarding_dismissed_at.present?
    assert @user.trial_mails_stopped?
    assert_not organizations(:one).demo?
  end

  test "配置場所7か所・班3つ・スタッフ15人(12人が出勤)・評価 S〜D・資格・NG ペアが入る" do
    in_demo do
      assert_equal 7, Post.count
      assert_equal 15, Staff.count
      assert_equal DemoSite.initial_attending_count, Staff.attending_on(@date).count
      assert_equal 12, DemoSite.initial_attending_count
      assert_equal 12, Staff.attending_on(@date + 1).count, "明日の分も出勤がある"
      assert_equal 7, Post.active_on(@date + 1).count
      assert_equal 2, Qualification.count
      assert_equal 1, NgPair.count
      assert RotationGroup.find_by!(name: DemoSite::STAY_GROUP).stays_put?

      book = ScoreBook.new(Staff.all.to_a, @date)
      grades = Staff.all.map { |staff| book.grade(staff).letter }.tally
      assert_equal({ "S" => 2, "A" => 4, "B" => 4, "C" => 4, "D" => 1 }, grades)
      assert_not staff_named(DemoSite.first_off_staff_name).in?(Staff.attending_on(@date))
    end
  end

  test "自動配置と時間割で、D は重要な配置場所に入らず、NG の2人は同じ配置場所に入らず、資格者が入り、休憩が回る" do
    in_demo do
      # 最初の手順(休みの人を1人出勤にする)をしてから
      staff_named(DemoSite.first_off_staff_name).work_histories.create!(work_date: @date)
      assignments, results = allocate_and_generate
      assert results.all? { |r| r[:success] }, "どの班の時間割もできる"

      d_staff = staff_named("井上 剛")
      ng_a, ng_b = DemoSite::NG_PAIR.first(2).map { |number| Staff.find_by!(employee_number: number) }
      important_ids = Post.where(name: %w[正面ゲート 東ゲート 案内所 防災センター]).ids

      # 自動配置の結果
      important_ids.each { |id| assert_not_includes Array(assignments[id.to_s]).map(&:to_i), d_staff.id }
      assignments.each_value { |ids| assert_not (ids.map(&:to_i) & [ ng_a.id, ng_b.id ]).size == 2 }

      slots = ScheduleSlot.where(work_date: @date).includes(:staff, :post).to_a
      duty = slots.select(&:duty?)
      # 時間割でも、D の人は重要な配置場所に入らない
      assert duty.none? { |slot| slot.staff_id == d_staff.id && important_ids.include?(slot.post_id) }
      # 同じ時刻に同じ配置場所へ NG の2人が入らない
      duty.group_by { |slot| [ slot.post_id, slot.start_time ] }.each_value do |same|
        assert_not ([ ng_a.id, ng_b.id ] - same.map(&:staff_id)).empty?
      end
      # 資格が要る配置場所には、どの時刻も資格者だけが入る
      { "防災センター" => "防災センター要員", "搬入口" => "交通誘導警備業務検定2級" }.each do |post_name, qualification|
        post_slots = duty.select { |slot| slot.post&.name == post_name }
        assert post_slots.any?
        post_slots.each do |slot|
          assert_includes slot.staff.qualifications.map(&:name), qualification, "#{slot.start_time.strftime('%H:%M')} の#{post_name}"
        end
      end
      # 休憩回し: 出勤の全員に、持ち場を離れる時間(休憩か待機)がある
      off = slots.reject(&:duty?).map(&:staff_id).uniq
      assert_equal Staff.attending_on(@date).ids.sort, off.sort
      # 「配置場所は固定」の班では、持ち場の人(防災センター・搬入口)にも休憩があり、その間は資格を持つ休憩回しの人が入る
      stay_post_ids = Post.where(rotation_group_code: DemoSite::STAY_GROUP).ids
      holders = duty.select { |slot| stay_post_ids.include?(slot.post_id) }.group_by(&:staff_id).max_by(2) { |_, list| list.size }.map(&:first)
      holders.each { |id| assert slots.any? { |slot| slot.staff_id == id && slot.rest? }, "#{Staff.find(id).name}に休憩がある" }
    end
  end

  test "消すと、見本の会社のデータがすべて消え、ほかの会社には触れない" do
    in_demo { allocate_and_generate }
    other_staff_count = Staff.unscoped.where.not(organization_id: @organization.id).count

    DemoSite.destroy!(@organization)

    assert_not Organization.exists?(@organization.id)
    assert_not User.exists?(@user.id)
    assert_not Site.unscoped.exists?(@site.id)
    assert_not Staff.unscoped.exists?(organization_id: @organization.id)
    assert_not WorkHistory.unscoped.exists?(site_id: @site.id)
    assert_not ScheduleSlot.unscoped.joins(:rotation_group).where(rotation_groups: { site_id: @site.id }).exists?
    assert_not ScheduleRecord.unscoped.exists?(site_id: @site.id)
    assert_equal other_staff_count, Staff.unscoped.count
  end

  test "見本でない会社は消さない" do
    assert_raises(ArgumentError) { DemoSite.destroy!(organizations(:one)) }
    assert Organization.exists?(organizations(:one).id)
  end

  test "期限を過ぎた見本だけを消す" do
    expired = 3.times.map { |i| DemoSite.create!(now: (7 + i).hours.ago).organization }

    assert_equal 3, DestroyExpiredDemosJob.perform_now
    assert_not Organization.where(id: expired.map(&:id)).exists?
    assert Organization.exists?(@organization.id), "期限の来ていない見本は消さない"
  end

  test "同時に生きている見本の数と、直近に作った数で、新しく作れるかが決まる" do
    assert DemoSite.available?
    stub_const(:ACTIVE_LIMIT, 1) { assert_not DemoSite.available? }
    stub_const(:RECENT_LIMIT, 1) { assert_not DemoSite.available? }
  end

  test "記録への書き写しは見本の現場を飛ばす" do
    in_demo { allocate_and_generate }
    ScheduleRecorder.record_all!(now: (@date + 2).in_time_zone.change(hour: 12))
    assert_not ScheduleRecord.unscoped.exists?(site_id: @site.id)
  end

  test "1つの見本に作れる数には上限がある" do
    in_demo do
      25.times { |i| Staff.create!(name: "追加#{i}") }
      staff = Staff.new(name: "41人目")
      assert_not staff.save
      assert_match "見本ではスタッフは40人までです", staff.errors.full_messages.join
    end
    # 本物の会社には上限を付けない
    Current.set(site: sites(:one), tenant_required: true) do
      41.times { |i| Staff.create!(name: "本物#{i}") }
    end
  end

  test "同時の数には、期限を過ぎてまだ消していない見本も入れる" do
    @organization.update!(demo_expires_at: 1.minute.ago, created_at: 1.hour.ago)
    stub_const(:ACTIVE_LIMIT, 1) { assert_not DemoSite.available? }
  end

  test "期限切れが1回分の数より多くても、無くなるまで続けて消す" do
    expired = 25.times.map { |i| DemoSite.create!(now: (7.hours + i.minutes).ago).organization }
    assert_equal 25, DemoSite.destroy_expired!(batch: 10, pause: 0)
    assert_not Organization.where(id: expired.map(&:id)).exists?
    assert Organization.exists?(@organization.id)
  end

  test "1回で使ってよい時間を過ぎたら、残りは次の回に回す" do
    3.times { |i| DemoSite.create!(now: (7.hours + i.minutes).ago) }
    assert_equal 0, DemoSite.destroy_expired!(pause: 0, time_limit: 0)
    assert_equal 3, Organization.demos.where(demo_expires_at: ..Time.current).count
  end

  test "消せない見本はあとに回し、ほかの見本は消し続ける" do
    stuck = DemoSite.create!(now: 9.hours.ago).organization
    others = 2.times.map { |i| DemoSite.create!(now: (7.hours + i.minutes).ago).organization }
    original = DemoSite.method(:destroy!)
    failing = ->(organization) { organization.id == stuck.id ? raise("消せない") : original.call(organization) }
    destroyed = nil
    DemoSite.stub(:destroy!, failing) { destroyed = DemoSite.destroy_expired!(batch: 1, pause: 0) }
    assert_equal 2, destroyed
    assert_not Organization.where(id: others.map(&:id)).exists?
    stuck.reload
    assert stuck.demo_expired?, "期限切れのまま(ログインは戻らない)"
    assert_operator stuck.demo_expires_at, :>, 8.hours.ago, "期限を今にずらして、あとに回す"
  end

  private

  def stub_const(name, value)
    original = DemoSite.const_get(name)
    DemoSite.send(:remove_const, name)
    DemoSite.const_set(name, value)
    yield
  ensure
    DemoSite.send(:remove_const, name)
    DemoSite.const_set(name, original)
  end
end
