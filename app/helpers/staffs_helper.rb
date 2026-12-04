module StaffsHelper
  STAFF_TYPE_SUGGESTIONS = %w[社員 アルバイト].freeze

  # 区分の入力欄の候補(datalist): 社員・アルバイトと、この会社のスタッフに既にある区分
  # (Staff は今の会社の人だけが見える)
  def staff_type_datalist(id = "staff-type-options")
    types = (STAFF_TYPE_SUGGESTIONS + Staff.where.not(staff_type: [ nil, "" ]).distinct.order(:staff_type).pluck(:staff_type)).uniq
            .select { |type| type.length <= StaffPasteParser::MAX_TYPE_LENGTH }
    tag.datalist(id:) { safe_join(types.map { |type| tag.option(value: type) }) }
  end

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
    # 今の画面のまま page だけ変える
    url_for(request.query_parameters.merge("page" => page, only_path: true))
  end

  # 評価の札(S〜D の文字)。意味はマウスを乗せると出る(読み上げにも意味を入れる)。
  # 責任者の画面だけで使う(共有ページなど、スタッフが見る所では使わない)。
  # 責任者が手動で固定した評価には、文字の右に小さな点の印(grade-badge-manual)を付ける。出勤3日で A のように、
  # 日数の目安と合わない人がいても、固定した評価だと分かるように(2026-12-04 本番の画面の見直し。意味は grade_legend)
  def grade_badge(score_book, staff)
    grade = score_book.grade(staff)
    note = [ "#{grade.letter} #{grade.meaning}" ]
    note << (grade.manual ? "責任者が手動で固定した評価（出勤の日数では変わりません）" : "自動（この現場で出勤#{grade.days}日）")
    note << "しばらく来ていないので1段下げています" if grade.dropped
    tag.span(class: [ "grade-badge", "grade-badge-#{grade.letter.downcase}", ("grade-badge-manual" if grade.manual) ], title: note.join("。")) do
      safe_join([ grade.letter, tag.span("（#{grade.meaning}#{"・手動で固定" if grade.manual}）", class: "sr-only") ])
    end
  end

  # 前の出勤から下げる日数以上あいている人の「久しぶり（◯日ぶり）」の札。
  # 出勤しているかは見ないので、その日に出勤している人だけに付けるのは呼ぶ側で絞る
  # (配置画面は出勤者だけを出す。スタッフ一覧は出勤の人だけに付ける)
  def returning_badge(score_book, staff)
    grade = score_book.grade(staff)
    return "" unless grade.returning

    tag.span("久しぶり（#{grade.gap}日ぶり）", class: "return-badge", title: "前の出勤から#{grade.gap}日あいています")
  end

  # 評価の札の意味(名札の近くに出す凡例)。配置・スタッフの登録・出勤登録・時間割の「お知らせ」で同じものを使う。
  # 自動の評価の目安の日数(現場の設定)と、手動で固定した評価の印の意味も添える
  def grade_legend(site = Current.site)
    tag.p(class: "grade-legend") do
      items = Staff::GRADES.map do |letter, meaning|
        tag.span(class: "grade-legend-item") { safe_join([ tag.span(letter, class: "grade-badge grade-badge-#{letter.downcase}"), meaning ], " ") }
      end
      notes = []
      if site
        notes << tag.span("印の無い評価は、この現場の出勤の日数で自動で決まります（B #{site.grade_b_days}日・A #{site.grade_a_days}日から。S・D は責任者が付けます）。",
                          class: "grade-legend-note")
      end
      notes << tag.span(class: "grade-legend-note") do
        safe_join([ tag.span("A", class: "grade-badge grade-badge-a grade-badge-manual", aria: { hidden: true }),
                    " のように点の付いた評価は、責任者が手動で固定したものです。手動で固定した評価は日数で変わりません。" ])
      end
      notes << tag.span("責任者だけが見られます（スタッフには見えません）", class: "grade-legend-note")
      safe_join(items + notes)
    end
  end

  # その配置場所が初めての人にだけ「初」を付ける
  def first_time_badge(score_book, staff, post)
    return "" if post.nil? || !score_book.first_time?(staff, post)

    tag.span("初", class: "exp-badge exp-badge-first", title: "この配置場所は初めて")
  end

  # ［配置から時間割まで作る］を押す前の確認に出す、出勤者の不足(DailyPlanBuilder.staff_shortage)。
  # 配置の画面(RotationsController#shortage_message)と同じ文にそろえる
  def plan_shortage_message(shortage)
    "出勤者が#{shortage[:short]}人足りません（必要 #{shortage[:required]}人 ／ 出勤 #{shortage[:attending]}人）。" \
      "人が入らない配置場所があります。"
  end
end
