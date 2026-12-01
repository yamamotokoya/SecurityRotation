require "test_helper"
require_relative "../test_helpers/shared_spot_site_helper"

# 休憩回しを「全体で回す」日に、ローテーションの中に特定時間の配置(Post#spot?)があるとき(本番 2026-12-02 の形。
# 組み立ては SharedSpotSiteHelper)。
# - 待機の人は全員「全体の休憩回し」になる(特定時間の配置の分で、1人だけ特定のローテーションの休憩要員に固定しない)
# - 配置場所の人は、自分の配置場所のローテーションのメンバーだけになる(ほかのローテーションのメンバーにならない)
class SharedReliefSpotPostsTest < ActiveSupport::TestCase
  include SharedSpotSiteHelper

  setup do
    @date = Date.current + 3
    build_shared_spot_site(@date)
  end

  def plan! = DailyPlanBuilder.new(date: @date).call

  def slots = ScheduleSlot.where(work_date: @date, rotation_group_id: [ @ike.id, @benten.id ]).to_a

  def record = SharedReliefScheduler.shared_records(Current.site.id, @date).first

  test "全体で回す日は、特定時間の配置の分で、待機の人を特定のローテーションの休憩要員にしない" do
    assert plan!.success?
    work_day = WorkDay.for(@date)
    standby = Staff.where(id: work_day.unassigned_staff_ids).to_a
    assert_equal 4, standby.size, "通常の配置場所の4人のほかは待機"

    forecast = RestForecast.new(Post.active_on(@date).to_a, Staff.attending_on(@date).to_a, work_day.assignments,
                                date: @date, unassigned: work_day.unassigned_staff_ids)
    standby.each do |staff|
      assert_equal :shared, forecast.destination_for(staff).kind, "#{staff.name}さんは全体の休憩回し(配置の画面の見込み)"
    end

    assert_equal [ @ike.id, @benten.id ].sort, record["group_ids"].sort
    assert_equal standby.map(&:id).sort, record["reliever_ids"].sort, "待機の人は全員、全体の休憩回し(共有の記録)"
    regulars_by_group(@date).each do |group, ids|
      assert_equal ids.sort, Array(record["regulars"][group.id.to_s]).sort, "#{group.name}の持ち場の人は、通常の配置場所の人だけ"
    end
  end

  test "全体で回す日は、配置場所の人を、ほかのローテーションのメンバーにしない" do
    assert plan!.success?
    regulars = regulars_by_group(@date)
    regulars.each do |group, ids|
      others = regulars.except(group).values.flatten
      members = group.staffs_on(@date).ids
      assert (ids - members).empty?, "#{group.name}の配置場所の人は#{group.name}のメンバー"
      assert_empty members & others, "#{group.name}のメンバーに、ほかのローテーションの配置場所の人が入らない"
    end
    # 配置場所の人のコマは、自分のローテーションの表に書く(ほかのローテーションの席へ回らない)
    regulars.each do |group, ids|
      assert slots.select { |slot| ids.include?(slot.staff_id) }.all? { |slot| slot.rotation_group_id == group.id },
             "#{group.name}の配置場所の人のコマは#{group.name}の表だけ"
    end
  end

  test "全体で回す日の特定時間の配置も、必要な時間はどのコマも人が入り、1日の休憩の差は1コマまで" do
    assert plan!.success?
    all = slots
    (@regular_posts.values.flatten + @spot_posts).each do |post|
      group = RotationGroup.find_by!(name: post.rotation_group_code)
      RotationScheduleGenerator.new(group, date: @date).time_slots.each do |from, to|
        from, to = ShiftClock.slot_minute(from), ShiftClock.slot_minute(to)
        next unless post.needed_between?(from, to)

        assert all.any? { |slot| slot.duty? && slot.post_id == post.id && slot.start_minute <= from && slot.end_minute >= to },
               "#{post.name} の #{ShiftClock.label(from)} が空いている"
      end
    end
    # 同じ人を同じ時間に二重に入れない
    all.group_by(&:staff_id).each_value do |list|
      list.combination(2).each { |a, b| assert_not(a.start_minute < b.end_minute && b.start_minute < a.end_minute, "#{a.staff.name}さんが二重") }
    end
    rests = @staffs.to_h { |staff| [ staff.id, all.select { |slot| slot.staff_id == staff.id && !slot.duty? }.sum { |slot| slot.end_minute - slot.start_minute } ] }
    assert_operator rests.values.max - rests.values.min, :<=, 30, "1日の休憩の差は1コマ(30分)まで: #{rests.values.sort.inspect}"
  end
end
