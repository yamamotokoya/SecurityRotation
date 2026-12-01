# 本番で作り手が見つけた形(2026-12-02 の上野の西園。2026-12-01 に写しで確かめた)を、テスト用に組み立てる。
# 休憩回しは「全体で回す」(Site#shared_relief)。ローテーションは2つ:
# - 池門 9:30〜17:00: 池門入口〈9:00〜16:00〉・池門出口〈9:00〜17:00〉と、特定時間の配置(Post#spot?)
#   管理扉〈9:30〜10:00〉・ビバリウム閉館〈16:00〜16:30〉・観覧通路入口〈16:00〜16:30〉・小獣館閉館〈16:30〜16:45〉・アイアイ(池門側)〈16:30〜17:00〉
# - 弁天 8:30〜17:00: 弁天入口〈8:30〜16:00〉・弁天出口(一日中)と、特定時間の配置 観覧通路出口〈16:00〜16:30〉・アイアイ(弁天側)〈16:30〜17:00〉
# 出勤8名(4人は通常の配置場所、4人は待機)
module SharedSpotSiteHelper
  def build_shared_spot_site(date)
    sites(:one).update!(start_time: "08:30", end_time: "17:00", shared_relief: true)
    Current.site = sites(:one).reload
    Current.work_date = date
    rotation = lambda do |name, from|
      RotationGroup.create!(name:, rotation_type: "multi_post", start_time: Time.zone.parse(from), end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    end
    place = lambda do |name, code, from, to, important: false|
      Post.create!(name:, rotation_type: code ? "multi_post" : "single_post", rotation_group_code: code, required_count: 1,
                   need_start: from.to_s, need_end: to.to_s, important:)
        .tap { |post| post.post_activations.create!(active_date: date) }
    end
    @ike = rotation.("池門", "09:30")
    @benten = rotation.("弁天", "08:30")
    @regular_posts = {
      @ike => [ place.("池門入口", "池門", "09:00", "16:00", important: true), place.("池門出口", "池門", "09:00", "17:00") ],
      @benten => [ place.("弁天入口", "弁天", "08:30", "16:00", important: true), place.("弁天出口", "弁天", nil, nil) ]
    }
    @spot_posts = [ place.("管理扉", "池門", "09:30", "10:00", important: true), place.("ビバリウム閉館", "池門", "16:00", "16:30", important: true),
                    place.("観覧通路入口", "池門", "16:00", "16:30"), place.("小獣館閉館", "池門", "16:30", "16:45", important: true),
                    place.("アイアイ(池門側)", "池門", "16:30", "17:00"), place.("観覧通路出口", "弁天", "16:00", "16:30"),
                    place.("アイアイ(弁天側)", "弁天", "16:30", "17:00", important: true) ]
    @staffs = (1..8).map { |i| Staff.create!(name: "出勤#{i}").tap { |s| s.work_histories.create!(work_date: date) } }
  end

  # ローテーションごとの、通常の配置場所に配置された人(配置の画面の名札)
  def regulars_by_group(date)
    assignments = WorkDay.for(date).assignments
    @regular_posts.transform_values { |posts| posts.flat_map { |post| Array(assignments[post.id.to_s]).map(&:to_i) } }
  end
end
