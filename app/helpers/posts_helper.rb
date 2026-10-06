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
end
