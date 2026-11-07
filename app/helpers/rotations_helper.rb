module RotationsHelper
  # 配置場所ごとの「足りているか」。配置のカードと、右側の「気をつけること」の両方で使う
  PostCheck = Struct.new(:staffs, :total_score, :count_ok, :score_ok, :qualification_coverage, keyword_init: true) do
    def qualification_ok = qualification_coverage.all? { |req, count| count >= req.required_count }
    def all_ok = count_ok && score_ok && qualification_ok
  end

  def post_assignment_check(post)
    @post_assignment_checks ||= {}
    @post_assignment_checks[post.id] ||= begin
      staffs = (@assignments[post.id.to_s] || []).filter_map { |id| @staffs_by_id[id.to_i] }
      total_score = staffs.sum { |s| @score_book.score(s) }
      PostCheck.new(
        staffs: staffs,
        total_score: total_score,
        count_ok: staffs.size >= post.required_count.to_i,
        score_ok: total_score >= (post.min_score || 0),
        qualification_coverage: @qualification_book.coverage(@requirements_by_post.fetch(post.id, []), staffs)
      )
    end
  end

  # 配置場所の札の文言。何が足りないかを短く出す
  def post_status_label(post, check)
    return "足りている" if check.all_ok
    return "#{post.required_count.to_i - check.staffs.size}人足りない" unless check.count_ok
    return "資格者が足りない" unless check.qualification_ok

    "目標の点に届かない"
  end
end
