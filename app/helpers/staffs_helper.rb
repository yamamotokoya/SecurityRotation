module StaffsHelper
  STAFFS_PER_PAGE = 20

  # ★ 追加: スタッフ一覧も配置場所一覧と同様、20人を超えたらページネーション
  # する。Staff.allはActiveRecord::Relationなので、配列に読み込む前に
  # limit/offsetで絞り込む。
  def paginate_staffs(staffs)
    total = staffs.size
    total_pages = [ (total.to_f / STAFFS_PER_PAGE).ceil, 1 ].max
    page = params[:page].to_i
    page = 1 if page < 1
    page = total_pages if page > total_pages

    { items: staffs.drop((page - 1) * STAFFS_PER_PAGE).first(STAFFS_PER_PAGE), page: page, total_pages: total_pages }
  end

  def staffs_pagination_url(page)
    # スタッフ一覧と名簿から加える画面の両方で使うので、今の画面のまま page だけ変える
    url_for(request.query_parameters.merge("page" => page, only_path: true))
  end

  # ★ 追加: そのポストでの慣れ度を「🔰初」「3回目」のような小さな札で表示する
  def experience_badge(score_book, staff, post)
    return "" if post.nil?

    count = score_book.experience(staff, post)
    if count.zero?
      tag.span("🔰初", class: "exp-badge exp-badge-first", title: "この配置場所は初めて")
    else
      tag.span("#{count + 1}回目", class: "exp-badge", title: "この配置場所での勤務は#{count + 1}日目")
    end
  end
end
