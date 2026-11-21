# 時間割の上の知らせを「お知らせ（◯件）」のボタンにまとめる(rotation_groups/_notice_box)。
# 知らせ1件 = Notice(文または HTML と、見た目の CSS のクラス)。CSS のクラスは今までの知らせと同じものを使う
# (rest-warning・qual-status-short など)。強い知らせ(本当の不足・休憩0分・時間の重なりなど)があると、ボタンを目立たせる
module NoticeBoxHelper
  STRONG_NOTICE_CLASSES = %w[rest-warning qual-status-short person-overlap-warning].freeze

  Notice = Data.define(:html, :css) do
    def strong? = css.to_s.split.intersect?(STRONG_NOTICE_CLASSES)
  end

  def notice_item(html, css) = Notice.new(html:, css:)

  # group_caution_messages の [文, CSS] の並びから
  def caution_notices(messages) = messages.map { |text, css| notice_item(text, css) }

  # 「配置場所は固定」の班の知らせ(SharedReliefScheduler.stay_warnings)
  def stay_warning_notices(warnings)
    Array(warnings).map { |warning| notice_item(safe_join([ tag.strong("「配置場所は固定」のローテーション: "), warning ]), "rest-warning rest-unshared") }
  end
end
