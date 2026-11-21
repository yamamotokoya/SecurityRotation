require "test_helper"

# 班の回り方「配置場所は固定」: 持ち場の人は1日同じ配置場所にいて、休憩回しの人だけが動いて休憩を回す
class StayRotationTest < ActiveSupport::TestCase
  setup do
    @date = Date.current
    @staffs = []
  end

  def stay_group(code, names, start: "08:00", finish: "12:00", minutes: 30, style: :stay)
    posts = names.map do |name|
      Post.create!(name:, rotation_type: "multi_post", rotation_group_code: code, required_count: 1)
        .tap { |post| post.post_activations.create!(active_date: @date) }
    end
    RotationGroup.create!(name: code, rotation_type: "multi_post", rotation_style: style, start_time: Time.zone.parse(start),
                          end_time: Time.zone.parse(finish), slot_duration_minutes: minutes)
    posts
  end

  def staff(name)
    Staff.create!(name:).tap do |s|
      s.work_histories.create!(work_date: @date)
      @staffs << s
    end
  end

  # 持ち場の人を配置場所ごとに1人ずつ決め、残りは待機(休憩回し)にする
  def keepers_for(posts) = posts.to_h { |post| [ post, staff("持ち場#{post.name}") ] }

  def assignments(*keeper_maps) = keeper_maps.reduce({}, :merge).to_h { |post, s| [ post.id.to_s, [ s.id ] ] }

  def generate!(assignments) = RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments:)

  def slots = ScheduleSlot.where(work_date: @date, staff_id: @staffs.map(&:id))

  def rest_counts = @staffs.to_h { |s| [ s.name, slots.where(staff: s, slot_type: %w[rest standby]).count ] }

  def assert_seats_filled_once(posts)
    times = slots.distinct.pluck(:start_time)
    assert times.any?
    times.each do |time|
      duty = slots.where(start_time: time, slot_type: :duty)
      assert_equal posts.map(&:id).sort, duty.pluck(:post_id).sort, "#{time.strftime('%H:%M')} の配置場所が全部ちょうど1人で埋まる"
    end
    double = slots.group_by { |slot| [ slot.staff_id, slot.start_time ] }.select { |_, list| list.size > 1 }
    assert_empty double, "同じ人が同じ時間に二重に入らない"
  end

  def assert_keepers_stay(keepers)
    keepers.each do |post, s|
      duty_posts = slots.where(staff: s, slot_type: :duty).distinct.pluck(:post_id)
      assert_equal [ post.id ], duty_posts, "#{s.name}さんは1日「#{post.name}」だけに入る"
      assert slots.where(staff: s, slot_type: :rest).exists?, "#{s.name}さんにも休憩が入る"
    end
  end

  test "1班・休憩回し1人: 持ち場の人は動かず、休憩回しの人が D→E→F と入り、全員の休憩の差がコマ1つ以内" do
    posts = stay_group("固定班", %w[D E F])
    keepers = keepers_for(posts)
    reliever = staff("休憩回し1")

    generate!(assignments(keepers))

    assert_seats_filled_once(posts)
    assert_keepers_stay(keepers)
    duty = slots.where(staff: reliever, slot_type: :duty).order(:start_time).map(&:post_id)
    assert_equal posts.map(&:id).sort, duty.uniq.sort, "休憩回しの人は D・E・F のすべてに入る"
    assert_equal posts.map(&:id), duty.first(3), "休む順番どおり D→E→F と入る"
    counts = rest_counts.values
    assert_operator counts.max - counts.min, :<=, 1, "休憩の差がコマ1つ以内: #{rest_counts}"

    record = SharedReliefScheduler.stay_record_for(RotationGroup.find_by!(name: "固定班"), @date)
    assert_equal [ reliever.id ], record["reliever_ids"]
    assert_empty SharedReliefScheduler.stay_warnings([ RotationGroup.find_by!(name: "固定班") ], @date)
  end

  test "2班・休憩回し1人: 休憩回しの人は両方の班を回る" do
    def_posts = stay_group("固定班", %w[D E F])
    gh_posts = stay_group("固定班2", %w[G H])
    keepers = keepers_for(def_posts).merge(keepers_for(gh_posts))
    reliever = staff("休憩回し1")

    generate!(assignments(keepers))

    all_posts = def_posts + gh_posts
    assert_seats_filled_once(all_posts)
    assert_keepers_stay(keepers)
    visited = slots.where(staff: reliever, slot_type: :duty).distinct.pluck(:post_id)
    assert (visited & def_posts.map(&:id)).any? && (visited & gh_posts.map(&:id)).any?, "休憩回しの人は両方の班に入る"
    groups = RotationGroup.where(name: %w[固定班 固定班2]).to_a
    assert_equal groups.map(&:id).sort, SharedReliefScheduler.stay_record_for(groups.first, @date)["group_ids"].sort
    counts = rest_counts.values
    assert_operator counts.max - counts.min, :<=, 1, "休憩の差がコマ1つ以内: #{rest_counts}"
  end

  test "2班・休憩回し2人: 2人の休憩の回数も、入る配置場所も偏らない" do
    def_posts = stay_group("固定班", %w[D E F], finish: "17:00")
    gh_posts = stay_group("固定班2", %w[G H], finish: "17:00")
    keepers = keepers_for(def_posts).merge(keepers_for(gh_posts))
    relievers = [ staff("休憩回し1"), staff("休憩回し2") ]

    generate!(assignments(keepers))

    assert_seats_filled_once(def_posts + gh_posts)
    assert_keepers_stay(keepers)
    counts = rest_counts.values
    assert_operator counts.max - counts.min, :<=, 1, "休憩の差がコマ1つ以内: #{rest_counts}"
    relievers.each do |r|
      per_post = slots.where(staff: r, slot_type: :duty).group(:post_id).count
      assert_equal 5, per_post.size, "#{r.name}さんは5カ所すべてに入る: #{per_post}"
      assert_operator per_post.values.max - per_post.values.min, :<=, 2, "#{r.name}さんの入る配置場所が偏らない: #{per_post}"
    end
  end

  test "資格の要る配置場所: 休憩回しに資格者がいなければ、その配置場所には資格者が入り続け、知らせが出る" do
    posts = stay_group("固定班", %w[D E F])
    license = Qualification.create!(name: "固定班の資格")
    posts.first.post_qualification_requirements.create!(qualification: license, required_count: 1)
    keepers = keepers_for(posts)
    keepers[posts.first].staff_qualifications.create!(qualification: license)
    staff("休憩回し1")

    generate!(assignments(keepers))

    slots.where(post: posts.first, slot_type: :duty).each do |slot|
      assert slot.staff.staff_qualifications.exists?(qualification: license), "#{slot.start_time.strftime('%H:%M')} の D には資格者が入る"
    end
    assert_seats_filled_once(posts)
    group = RotationGroup.find_by!(name: "固定班")
    assert(SharedReliefScheduler.stay_warnings([ group ], @date).any? { |w| w.include?("「D」は資格（固定班の資格）が要ります") })
  end

  test "資格の要る配置場所: 休憩回しに資格者がいれば、その人が入って D の人も休める" do
    posts = stay_group("固定班", %w[D E F])
    license = Qualification.create!(name: "固定班の資格")
    posts.first.post_qualification_requirements.create!(qualification: license, required_count: 1)
    keepers = keepers_for(posts)
    keepers[posts.first].staff_qualifications.create!(qualification: license)
    staff("休憩回し1").staff_qualifications.create!(qualification: license)

    generate!(assignments(keepers))

    assert_keepers_stay(keepers)
    assert_empty SharedReliefScheduler.stay_warnings([ RotationGroup.find_by!(name: "固定班") ], @date)
  end

  test "休憩回しが0人なら、持ち場の人はそのまま入り続け、休憩が入らないと知らせる" do
    posts = stay_group("固定班", %w[D E F])
    keepers = keepers_for(posts)

    generate!(assignments(keepers))

    assert_seats_filled_once(posts)
    assert_equal 0, slots.where(slot_type: %w[rest standby]).count
    group = RotationGroup.find_by!(name: "固定班")
    assert(SharedReliefScheduler.stay_warnings([ group ], @date).any? { |w| w.include?("休憩回しの人がいないため") })
  end

  test "コマの刻みが違う「配置場所は固定」の班は共有せず、休憩回しの人を分けて回し、知らせる" do
    def_posts = stay_group("固定班", %w[D E F])
    gh_posts = stay_group("固定班2", %w[G H], minutes: 60)
    keepers = keepers_for(def_posts).merge(keepers_for(gh_posts))
    relievers = [ staff("休憩回し1"), staff("休憩回し2") ]

    generate!(assignments(keepers))

    def_group = RotationGroup.find_by!(name: "固定班")
    gh_group = RotationGroup.find_by!(name: "固定班2")
    assert_not_equal SharedReliefScheduler.stay_record_for(def_group, @date), SharedReliefScheduler.stay_record_for(gh_group, @date)
    relievers.each do |r|
      assert_equal 1, slots.where(staff: r).distinct.count(:rotation_group_id), "#{r.name}さんはどちらか一方の班だけを回る"
    end
    assert_keepers_stay(keepers)
    assert(SharedReliefScheduler.stay_warnings([ def_group, gh_group ], @date).any? { |w| w.include?("休憩回しの人を共有できません") })
  end

  test "「複数の配置場所を回る」班は今のまま回り、「配置場所は固定」の班とは休憩回しを共有しない" do
    Site.update_all(shared_relief: true)
    abc = stay_group("回る班", %w[A B C], style: :rotate)
    def_posts = stay_group("固定班", %w[D E F])
    keepers = keepers_for(abc).merge(keepers_for(def_posts))
    staff("待機1")
    staff("待機2")

    generate!(assignments(keepers))

    rotate_group = RotationGroup.find_by!(name: "回る班")
    stay = RotationGroup.find_by!(name: "固定班")
    keepers_for_abc = keepers.slice(*abc).values
    assert(keepers_for_abc.any? { |s| slots.where(staff: s, slot_type: :duty).distinct.count(:post_id) > 1 }, "回る班の人は複数の配置場所を回る")
    assert_not SharedReliefScheduler.shared_on?(rotate_group, @date) && SharedReliefScheduler.stay_record_for(rotate_group, @date)
    assert_nil SharedReliefScheduler.stay_record_for(rotate_group, @date)
    assert_not_includes Array(SharedReliefScheduler.saved(stay.site_id, @date)["group_ids"]), stay.id
    assert_keepers_stay(keepers.slice(*def_posts))
    assert_empty SharedReliefScheduler.unshared_groups([ rotate_group, stay ], @date), "「配置場所は固定」の班は、共有できていない班として数えない"
  end

  test "1班だけ作り直しても、まとまりごと作り直されて二重配置にならず、例外配置の休憩は守られる" do
    def_posts = stay_group("固定班", %w[D E F])
    gh_posts = stay_group("固定班2", %w[G H])
    keepers = keepers_for(def_posts).merge(keepers_for(gh_posts))
    staff("休憩回し1")
    generate!(assignments(keepers))
    gh_group = RotationGroup.find_by!(name: "固定班2")
    worker = keepers[gh_posts.first]
    time = slots.where(staff: worker, slot_type: :duty).order(:start_time).first.start_time
    gh_group.schedule_overrides.create!(staff: worker, work_date: @date, start_time: time, slot_type: :rest)

    assert RotationScheduleGenerator.new(gh_group, date: @date).call

    assert slots.where(staff: worker, start_time: time, slot_type: :rest).exists?, "例外配置の休憩が守られる"
    assert_seats_filled_once(def_posts + gh_posts)
    assert_keepers_stay(keepers)
  end

  test "「複数の配置場所を回る」に戻して作り直すと、その班はまとまりから外れて今までどおり回る" do
    def_posts = stay_group("固定班", %w[D E F])
    keepers = keepers_for(def_posts)
    staff("休憩回し1")
    generate!(assignments(keepers))
    group = RotationGroup.find_by!(name: "固定班")

    group.update!(rotation_style: :rotate)
    assert RotationScheduleGenerator.new(group, date: @date).call

    assert_nil SharedReliefScheduler.stay_record_for(group, @date)
    assert_equal @staffs.size, slots.distinct.count(:staff_id), "全員が時間割に入っている"
    assert(keepers.values.any? { |s| slots.where(staff: s, slot_type: :duty).distinct.count(:post_id) > 1 }, "持ち場の人も回る")
  end

  test "時間割を作ってから「配置場所は固定」に変えて作り直すと、自動配置で入った配置場所に留まる" do
    def_posts = stay_group("固定班", %w[D E F], style: :rotate)
    keepers = keepers_for(def_posts)
    staff("休憩回し1")
    work_day = WorkDay.for(@date)
    work_day.update!(assignments: assignments(keepers))
    generate!(work_day.assignments)
    group = RotationGroup.find_by!(name: "固定班")

    group.update!(rotation_style: :stay)
    assert RotationScheduleGenerator.new(group, date: @date).call

    assert_keepers_stay(keepers)
    assert SharedReliefScheduler.stay_record_for(group, @date)
  end

  test "休憩の見込みは「配置場所は固定」のまとまりで数え、待機の人は休憩回しになる" do
    def_posts = stay_group("固定班", %w[D E F])
    gh_posts = stay_group("固定班2", %w[G H])
    keepers = keepers_for(def_posts).merge(keepers_for(gh_posts))
    reliever = staff("休憩回し1")

    forecast = RestForecast.new(def_posts + gh_posts, @staffs, assignments(keepers), date: @date)

    unit = forecast.for_post(def_posts.first)
    assert_same unit, forecast.for_post(gh_posts.first), "2班で1つのまとまり"
    assert unit.stay
    assert_equal [ 6, 5 ], [ unit.people, unit.seats ]
    assert forecast.shared_post?(def_posts.first)
    assert forecast.destination_for(reliever).stay
    assert_equal :shared, forecast.destination_for(reliever).kind
  end

  test "D の人は、重要な配置場所のない「配置場所は固定」のまとまりの休憩回しへ先に回り、そのときは知らせない" do
    def_posts = stay_group("固定班", %w[D E F])
    def_posts.first.update!(important: true)
    gh_posts = stay_group("固定班2", %w[G H], minutes: 60) # 刻みが違うので別のまとまり
    keepers = keepers_for(def_posts).merge(keepers_for(gh_posts))
    careful = staff("大川").tap { |s| s.update!(grade_override: "D") }

    forecast = RestForecast.new(def_posts + gh_posts, @staffs, assignments(keepers), date: @date)

    assert forecast.destination_for(careful).stay
    assert_equal 3, forecast.for_post(gh_posts.first).people, "D の人は G・H のまとまりへ入る"
    assert_empty forecast.stay_caution_texts
    assert forecast.stay_post?(def_posts.first)
  end

  test "D の人が重要な配置場所のあるまとまりの休憩回しになると、知らせの文が出る" do
    def_posts = stay_group("固定班", %w[D E F])
    def_posts.second.update!(important: true)
    keepers = keepers_for(def_posts)
    staff("大川").update!(grade_override: "D")

    forecast = RestForecast.new(def_posts, @staffs, assignments(keepers), date: @date)

    assert_equal [ "「固定班」のローテーション（配置場所は固定）には重要な配置場所「E」があり、要注意（D）の大川さんが休憩回しで入ります。" ],
                 forecast.stay_caution_texts
  end

  test "重要な配置場所のない「配置場所は固定」の班では、休憩回しが D の人でも知らせない" do
    def_posts = stay_group("固定班", %w[D E F])
    keepers = keepers_for(def_posts)
    staff("大川").update!(grade_override: "D")

    forecast = RestForecast.new(def_posts, @staffs, assignments(keepers), date: @date)

    assert_empty forecast.stay_caution_texts
  end

  test "2人の配置場所で、NGペアの休憩回しどうしを同じコマに一緒に入れない" do
    post = Post.create!(name: "二人席", rotation_type: "multi_post", rotation_group_code: "固定班", required_count: 2)
    post.post_activations.create!(active_date: @date)
    RotationGroup.create!(name: "固定班", rotation_type: "multi_post", rotation_style: :stay, start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("12:00"), slot_duration_minutes: 30)
    keepers = [ staff("持ち場1"), staff("持ち場2") ]
    x = staff("休憩回しX")
    y = staff("休憩回しY")
    NgPair.create!(staff: x, ng_staff: y, reason: "検証")

    generate!({ post.id.to_s => keepers.map(&:id) })

    slots.where(slot_type: :duty).group_by(&:start_time).each do |time, list|
      assert_not ([ x.id, y.id ] - list.map(&:staff_id)).empty?, "#{time.strftime('%H:%M')} にNGペアが一緒に入らない"
      assert_equal 2, list.size, "#{time.strftime('%H:%M')} の二人席は2人で埋まる"
    end
    assert slots.where(staff: keepers, slot_type: :rest).exists?, "持ち場の人も休める"
  end

  test "持ち場の人がいない資格の要る席には、資格のない休憩回しを入れず、空けておく" do
    posts = stay_group("固定班", %w[D E F])
    license = Qualification.create!(name: "固定班の資格")
    posts.first.post_qualification_requirements.create!(qualification: license, required_count: 1)
    keepers = keepers_for(posts.drop(1))
    reliever = staff("休憩回し1")

    generate!(assignments(keepers))

    assert_empty slots.where(post: posts.first, slot_type: :duty).to_a, "資格のない人は D に入らない"
    assert slots.where(staff: reliever, slot_type: :duty).exists?, "休憩回しの人は E・F の休憩に入る"
    warnings = SharedReliefScheduler.stay_warnings([ RotationGroup.find_by!(name: "固定班") ], @date)
    assert(warnings.any? { |w| w.start_with?("「D」は、資格やNGペアのため入れる人がいない時間があり") }, "空いた席を知らせる")
  end

  test "例外配置で資格者の持ち場の人を休ませたコマも、資格のない休憩回しは入れない" do
    posts = stay_group("固定班", %w[D E F])
    license = Qualification.create!(name: "固定班の資格")
    posts.first.post_qualification_requirements.create!(qualification: license, required_count: 1)
    keepers = keepers_for(posts)
    keepers[posts.first].staff_qualifications.create!(qualification: license)
    staff("休憩回し1")
    generate!(assignments(keepers))
    group = RotationGroup.find_by!(name: "固定班")
    time = slots.where(staff: keepers[posts.first], slot_type: :duty).order(:start_time).first.start_time
    group.schedule_overrides.create!(staff: keepers[posts.first], work_date: @date, start_time: time, slot_type: :rest)

    RotationScheduleGenerator.new(group, date: @date).call

    slots.where(post: posts.first, slot_type: :duty).each do |slot|
      assert slot.staff.staff_qualifications.exists?(qualification: license), "#{slot.start_time.strftime('%H:%M')} の D に資格のない人が入らない"
    end
    assert_not slots.where(post: posts.first, start_time: time, slot_type: :duty).exists?, "例外配置のコマは D を空ける"
  end

  test "作り直しに失敗したときは、記録も時間割も元のまま残る" do
    posts = stay_group("固定班", %w[D E F])
    keepers = keepers_for(posts)
    staff("休憩回し1")
    generate!(assignments(keepers))
    group = RotationGroup.find_by!(name: "固定班")
    before = slots.count
    generator = RotationScheduleGenerator.new(group.reload, date: @date)
    # コマが作れないようにする(始業 = 終業は24時間の当務になったので、刻みを空にして作り直しを失敗させる)
    no_slots = Struct.new(:time_slots) { def call = false }.new([])

    RotationScheduleGenerator.stub(:new, ->(*, **) { no_slots }) { assert_not generator.call }

    assert SharedReliefScheduler.stay_record_for(group, @date), "記録は残る"
    assert_equal before, slots.count, "時間割も残る"
  end

  test "記録にいない2人を入れ替えても、「配置場所は固定」の記録は書き換えない" do
    posts = stay_group("固定班", %w[D E F])
    keepers = keepers_for(posts)
    staff("休憩回し1")
    generate!(assignments(keepers))
    outsiders = [ Staff.create!(name: "外1"), Staff.create!(name: "外2") ]
    record = SharedReliefScheduler.saved(posts.first.site_id, @date)
    updated_at = WorkDay.find_by!(date: @date).updated_at

    SharedReliefScheduler.swap_in_stay_records!(posts.first.site_id, @date, outsiders.first.id, outsiders.last.id)

    assert_equal record, SharedReliefScheduler.saved(posts.first.site_id, @date)
    assert_equal updated_at, WorkDay.find_by!(date: @date).updated_at
  end

  test "その日だけ単独で使う配置場所は、「配置場所は固定」のまとまりに入れない(自動配置・見込み・時間割で同じ)" do
    posts = stay_group("固定班", %w[D E F])
    posts.last.post_activations.find_by!(active_date: @date).update!(solo: true)
    keepers = keepers_for(posts)
    staff("休憩回し1")

    forecast = RestForecast.new(posts, @staffs, assignments(keepers), date: @date)
    assert forecast.stay_post?(posts.first)
    assert_not forecast.stay_post?(posts.last), "見込み: 単独の F はまとまりに入れない"
    assert_not RotationScheduleGenerator.shared_cluster_ids(posts, @date).include?(RotationScheduleGenerator.cluster_id(RotationScheduleGenerator.group_key_for(posts.last, @date)))

    generate!(assignments(keepers))

    record = SharedReliefScheduler.stay_record_for(RotationGroup.find_by!(name: "固定班"), @date)
    assert_not_includes record["homes"].values, posts.last.id, "時間割: F はまとまりに入らない"
    keepers.slice(*posts.first(2)).each do |post, s|
      assert_equal [ post.id ], slots.where(staff: s, slot_type: :duty).distinct.pluck(:post_id), "#{s.name}さんは動かない"
    end
  end
end
