require "test_helper"

# 配置場所の「必要な勤務」(PostSiteShift。作り手の決め 2026-12-17)。
# 早番 06:00〜15:00・遅番 14:00〜23:00 のように重なる勤務でも、遅番だけの配置場所は早番の配置・時間割・人数に出ない
class PostSiteShiftsTest < ActiveSupport::TestCase
  setup do
    @day = Date.current + 10
    Current.work_date = @day
    @site = sites(:one).reload
    Current.site = @site
    @site.update!(start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("23:00"))
    @early = SiteShift.create!(start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("15:00"), position: 0)
    @late = SiteShift.create!(start_time: Time.zone.parse("14:00"), end_time: Time.zone.parse("23:00"), position: 1)
    @gate = Post.create!(name: "勤務試し正門", rotation_type: "multi_post", rotation_group_code: "勤務試しまわり", base_post: true)
    @east = Post.create!(name: "勤務試し東口", rotation_type: "multi_post", rotation_group_code: "勤務試しまわり", base_post: true)
    @dock = Post.create!(name: "勤務試し搬入口", rotation_type: "single_post", base_post: true)
    @night_desk = Post.create!(name: "勤務試し夜間受付", rotation_type: "single_post", base_post: true)
    # 重なる時間(14:00〜15:00)の中の短い配置(1コマ以内。休憩中の人が入る)
    @short = Post.create!(name: "勤務試し搬入立会", rotation_type: "single_post", base_post: true, need_start: "14:00", need_end: "14:30")
    [ @east, @night_desk, @short ].each { |post| assert post.set_shifts!([ @late.id ]), post.errors.full_messages.join }
  end

  def attend(name, shift) = Staff.create!(name:, staff_type: "アルバイト").tap { |staff| assert staff.attend_on!(@day, shift) }
  def late_only = [ @east, @night_desk, @short ]
  def post_ids_in(shift)
    groups = RotationGroup.unscoped.where(site_id: @site.id, site_shift_id: shift.id).select(:id)
    ScheduleSlot.unscoped.where(rotation_group_id: groups, work_date: @day).where.not(post_id: nil).distinct.pluck(:post_id)
  end

  test "遅番だけの配置場所は、時間が重なっていても早番のその日の配置場所に出ない。遅番には出る" do
    early_ids = Current.set(site_shift: @early) { Post.active_on(@day).ids }
    late_ids = Current.set(site_shift: @late) { Post.active_on(@day).ids }

    assert_equal [ @gate, @dock ].map(&:id).sort, (early_ids & (late_only + [ @gate, @dock ]).map(&:id)).sort
    assert_equal (late_only + [ @gate, @dock ]).map(&:id).sort, (late_ids & (late_only + [ @gate, @dock ]).map(&:id)).sort
    assert_equal (late_only + [ @gate, @dock ]).map(&:id).sort, (Post.active_on(@day).ids & (late_only + [ @gate, @dock ]).map(&:id)).sort,
                 "勤務が決まっていなければ絞らない"
  end

  test "自動配置・時間割・休憩中の人が入る短い配置: 遅番だけの配置場所は早番に入らない" do
    %w[早川 早田 早見 早瀬].each { |name| attend(name, @early) }
    %w[遅野 遅沢 遅塚 遅林 遅原].each { |name| attend(name, @late) }

    assert_equal :created, DailyPlanBuilder.new(date: @day).call.status

    early_assigned = Current.set(site_shift: @early) { WorkDay.for(@day).assignments.keys.map(&:to_i) }
    assert_empty early_assigned & late_only.map(&:id)
    assert_empty post_ids_in(@early) & late_only.map(&:id)
    assert_includes post_ids_in(@late), @night_desk.id
    assert_includes post_ids_in(@late), @east.id
  end

  test "「◯人足りない」と時間割の空きの知らせ: 遅番だけの配置場所を早番で数えない" do
    attend("早川", @early)
    %w[遅野 遅沢 遅塚 遅林 遅原].each { |name| attend(name, @late) }

    result = DailyPlanBuilder.new(date: @day).call
    early = result.shift_results.find { |shift_result| shift_result.shift == @early }
    assert_equal 2, early.shortage[:required], "早番は正門・搬入口の2人"

    gap_posts = Current.set(site_shift: @early) { PostGapBook.new(@day).gaps.map(&:post) }
    assert_empty gap_posts & late_only
  end

  test "休憩の見込みは、早番の配置場所だけで見る" do
    staffs = %w[早川 早田 早見].map { |name| attend(name, @early) }
    Current.set(site_shift: @early) do
      posts = Post.active_on(@day).includes(:post_activations).to_a
      assert_empty posts & late_only
      forecast = RestForecast.new(posts, staffs, {}, date: @day)
      assert_not_nil forecast
    end
  end

  test "その日の配置場所の画面で数える短い配置(short_on?)も、遅番だけなら早番の休憩中の人を当てない" do
    %w[早川 早田 早見 早瀬].each { |name| attend(name, @early) }
    attend("遅野", @late)
    assert @short.short_on?(@day)

    DailyPlanBuilder.new(date: @day).call

    assert_not_includes post_ids_in(@early), @short.id
  end

  test "必要な勤務は、全部を外しては保存できない。ほかの現場の勤務も受け付けない" do
    other_site = sites(:two)
    other_shift = Current.set(site: other_site) { SiteShift.create!(site: other_site, start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("15:00")) }

    assert_not @gate.set_shifts!([])
    assert_match "勤務を1つ以上選んでください", @gate.errors.full_messages.join
    assert_not @gate.set_shifts!([ other_shift.id ])
    assert_not @gate.set_shifts!([ @early.id, other_shift.id ])
    assert_empty PostSiteShift.unscoped.where(post_id: @gate.id), "弾いたときは何も書かない"
  end

  test "全部の勤務を選ぶと行を持たない(全部の勤務で使う)。一部だけなら、その勤務の行" do
    assert @east.set_shifts!([ @early.id, @late.id ])
    assert_empty PostSiteShift.unscoped.where(post_id: @east.id)
    assert_equal [ @early.id, @late.id ], @east.reload.shift_ids

    assert @east.set_shifts!([ @early.id ])
    assert_equal [ @early.id ], @east.reload.shift_ids
  end

  test "勤務を消すと、その勤務の行も消える。その勤務だけの配置場所は全部の勤務に戻る" do
    evening = SiteShift.create!(start_time: Time.zone.parse("18:00"), end_time: Time.zone.parse("23:00"), position: 2)
    assert @gate.set_shifts!([ @early.id, evening.id ])

    evening.destroy!

    assert_equal [ @early.id ], @gate.reload.shift_ids
    @late.destroy!
    assert_empty PostSiteShift.unscoped.where(post_id: Post.unscoped.where(site_id: @site.id).select(:id)), "分けるのをやめたら行は残らない"
  end
  test "勤務を消して、残る勤務の全部を選んだことになった配置場所は、決まりを持たない(全部の勤務で使う)" do
    evening = SiteShift.create!(start_time: Time.zone.parse("18:00"), end_time: Time.zone.parse("23:00"), position: 2)
    assert @gate.set_shifts!([ @early.id, @late.id ])

    evening.destroy!

    assert_equal 0, PostSiteShift.unscoped.where(post_id: @gate.id).count
    assert_equal [ @late.id ], @night_desk.reload.shift_ids, "一部の勤務だけの配置場所はそのまま"
  end

  test "写しの時間割は、今のタブに関係なく写しの勤務で使う配置場所で作る" do
    copy = Current.set(site_shift: @early) { RotationGroup.for_post!(@gate).tap { |group| group.post_ids |= [ @east.id ] } }
    PostActivation.replace_on!(@day, [ @gate, @east ].to_h { |post| [ post.id, false ] })
    assert_equal [ @gate.id ], Current.set(site_shift: @late) { copy.posts_on(@day).ids }
  end
end
