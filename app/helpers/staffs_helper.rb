module StaffsHelper
  STAFFS_PER_PAGE = 20

  # ★ 追加: スタッフ一覧も配置場所一覧と同様、20人を超えたらページネーション
  # する。Staff.allはActiveRecord::Relationなので、配列に読み込む前に
  # limit/offsetで絞り込む。
  def paginate_staffs(relation)
    total = relation.count
    total_pages = [ (total.to_f / STAFFS_PER_PAGE).ceil, 1 ].max
    page = params[:page].to_i
    page = 1 if page < 1
    page = total_pages if page > total_pages

    { items: relation.limit(STAFFS_PER_PAGE).offset((page - 1) * STAFFS_PER_PAGE), page: page, total_pages: total_pages }
  end

  def staffs_pagination_url(page)
    staffs_path(request.query_parameters.merge("page" => page))
  end
end
