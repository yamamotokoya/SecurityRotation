module PostsHelper
  POSTS_PER_PAGE = 20

  # ★ 追加: 単独交代／固定配置／例外専用の各欄は、循環グループと違って
  # 件数が多くなりがちなので、20件を超えたら欄の中でページネーションする。
  # ActiveRecordのスコープではなく配列(select済み)を対象にした簡易実装。
  def paginate_posts(posts, param_name)
    total_pages = [ (posts.size.to_f / POSTS_PER_PAGE).ceil, 1 ].max
    page = params[param_name].to_i
    page = 1 if page < 1
    page = total_pages if page > total_pages

    offset = (page - 1) * POSTS_PER_PAGE
    { items: posts[offset, POSTS_PER_PAGE] || [], page: page, total_pages: total_pages }
  end

  # ページネーションリンク用のURL。他の欄のページ指定(他のparam_name)は
  # 維持したまま、対象の欄のページだけ書き換える。
  def posts_pagination_url(param_name, page)
    posts_path(request.query_parameters.merge(param_name.to_s => page))
  end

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
