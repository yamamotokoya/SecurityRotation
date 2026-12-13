require "test_helper"

# 勤務(SiteShift の先頭。勤務を分ける 2026-12-11)
class SiteShiftTest < ActiveSupport::TestCase
  setup do
    @site = sites(:one)
  end

  def shift(start_time, end_time, **options)
    SiteShift.create!(start_time: Time.zone.parse(start_time), end_time: Time.zone.parse(end_time), **options)
  end

  def names = SiteShift.order(:position, :id).pluck(:name)

  test "昼の勤務1つは日勤、2つは早番・遅番、3つは早番・中番・遅番、4つは早番・中番1・中番2・遅番" do
    shift("09:00", "18:00")
    assert_equal %w[日勤], names
    shift("14:00", "23:00", position: 1)
    assert_equal %w[早番 遅番], names
    shift("10:00", "19:00", position: 2)
    assert_equal %w[早番 遅番 中番], names, "名前は始まりの早い順に付ける(並び順はそのまま)"
    shift("12:00", "21:00", position: 3)
    assert_equal %w[早番 遅番 中番1 中番2], names
  end

  test "夜をまたぐ勤務は夜勤、24時間は当務。昼の勤務の数には入れない" do
    shift("08:00", "17:00")
    shift("22:00", "06:00", position: 1)
    assert_equal %w[日勤 夜勤], names
    SiteShift.destroy_all
    shift("09:00", "09:00")
    assert_equal %w[当務], names
  end

  test "同じ名前が重なれば番号を付ける" do
    shift("20:00", "05:00")
    shift("22:00", "07:00", position: 1)
    assert_equal %w[夜勤1 夜勤2], names
  end

  test "利用者が直した名前は付け直さない。空にすれば自動に戻る" do
    first = shift("06:00", "15:00")
    first.update!(name: "朝", auto_name: false)
    shift("14:00", "23:00", position: 1)
    assert_equal %w[朝 遅番], names
    first.update!(name: "")
    assert_equal %w[早番 遅番], names
  end

  test "名前は6文字まで、勤務は4つまで" do
    assert_not SiteShift.new(name: "七文字の勤務名", auto_name: false, start_time: Time.zone.parse("09:00"), end_time: Time.zone.parse("12:00")).valid?
    4.times { |i| shift("0#{i}:00", "0#{i + 1}:00", position: i) }
    extra = SiteShift.new(start_time: Time.zone.parse("10:00"), end_time: Time.zone.parse("11:00"))
    assert_not extra.valid?
    assert_includes extra.errors[:base], "勤務は4つまでです"
  end

  test "時間は勤務日の0時からの分で、夜をまたげば翌日の時刻。書き方は「22:00〜翌06:00」" do
    night = shift("22:00", "06:00")
    assert_equal [ 22 * 60, 30 * 60 ], night.window
    assert_equal "22:00〜翌06:00", night.hours_label
    assert_equal "09:00〜翌09:00（24時間）", shift("09:00", "09:00").hours_label
  end

  test "2つ以上で勤務を分けた現場になる" do
    assert_not @site.split_shifts?
    shift("06:00", "15:00")
    assert_not @site.split_shifts?, "1つだけなら分けていない"
    shift("14:00", "23:00", position: 1)
    assert @site.split_shifts?
  end

  test "始業から終業まで9時間を超える現場に、勤務を分ける案内を出す" do
    @site.update!(start_time: Time.zone.parse("09:00"), end_time: Time.zone.parse("18:00"))
    assert_not @site.suggest_split?, "ちょうど9時間なら出さない"
    @site.update!(end_time: Time.zone.parse("19:00"))
    assert @site.suggest_split?
  end

  test "いまの時刻に動いている勤務を選ぶ。引き継ぎの時間はあとから始まった勤務、前の日の夜勤が続いていればそれ" do
    early = shift("08:00", "15:00")
    late = shift("14:00", "20:00", position: 1)
    night = shift("22:00", "06:00", position: 2)
    at = ->(hour, min = 0) { Date.current.then { |day| Time.zone.local(day.year, day.month, day.day, hour, min) } }
    assert_equal early, SiteShift.current_for(@site, now: at.(9))
    assert_equal late, SiteShift.current_for(@site, now: at.(14, 30))
    assert_equal night, SiteShift.current_for(@site, now: at.(5, 30))
    assert_equal early, SiteShift.current_for(@site, now: at.(7)), "どれも動いていなければ、これから始まる勤務"
  end

  test "時刻を変えると、その勤務のローテーションの写しの時刻もそろう" do
    early = shift("06:00", "15:00")
    shift("14:00", "23:00", position: 1)
    post = Post.create!(name: "正門", rotation_type: "single_post")
    copy = Current.set(site_shift: early) { RotationGroup.for_post!(post) }
    early.update!(start_time: Time.zone.parse("07:00"))
    assert_equal "07:00", copy.reload.start_time.strftime("%H:%M")
  end
end
