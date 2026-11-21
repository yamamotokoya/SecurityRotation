module PostsHelper
  # 負担度の数字を画面の書き方にする(2 → "2"、2.5 → "2.5")
  def burden_text(value)
    value = BigDecimal(value.to_s)
    value.frac.zero? ? value.to_i.to_s : value.to_s("F")
  end

  # 負担度の選択肢(配置場所のフォーム)。空は「設定しない」(1〈普通〉として数える)
  def burden_options
    [ [ "設定しない", "" ] ] + Post::BURDENS.map { |value| [ burden_text(value), burden_text(value) ] }
  end

  # 負担度をドクロの数で出す(1 → 1つ、1.5 → 1つ半、3 → 3つ)。半分は左半分だけ見せる。
  # 設定していない配置場所(nil)には何も出さない。出すのは配置場所の画面と自動配置の画面だけ
  # (時間割の画面・共有リンクには出さない。Post の先頭)
  # ドクロだけだと何の印か分からないので、前に小さく「負担度」と書く。
  # 見出しに「負担度」とある所(配置場所の詳細)は word: false で印だけにする
  def burden_skulls(post, word: true)
    return if post.burden.nil?

    label = "負担度 #{burden_text(post.burden)}"
    whole = post.burden.floor
    half = post.burden.frac.positive?
    tag.span(class: "burden-skulls", role: "img", title: label, aria: { label: }) do
      safe_join((word ? [ tag.span("負担度", class: "burden-skulls-word") ] : []) +
                Array.new(whole) { icon(:skull, small: true) } +
                (half ? [ tag.span(icon(:skull, small: true), class: "burden-skull-half") ] : []))
    end
  end
end
