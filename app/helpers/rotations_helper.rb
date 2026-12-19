module RotationsHelper
  # 自動配置の方針の説明(配置の画面で、畳んだ「方針の説明を見る」の中に出す)
  def policy_descriptions
    {
      "standard" => safe_join([ tag.strong("標準（条件を守る）"), "　配置場所の条件（重要・A以上の人数・資格）を先に満たします。重要な配置場所（それを含むローテーションも）には S → A → B → C の順に入れ、D の人は入れません。ほかの配置場所は評価の低い人から入れて、S・A を残します。" ]),
      "balanced_pair" => safe_join([ tag.strong("A以上と C を組ませる"), "　条件を満たしたうえで、重要でない配置場所に A以上の人と C（新人）を交互に入れます。現場で教えながら回したいとき向け。重要な配置場所（それを含むローテーションも）は、標準と同じく S → A → B → C の順です。" ])
    }.slice(*StaffAllocator::POLICIES.keys)
  end

  # 配置場所ごとの「足りているか」。配置のカードと、右側の「気をつけること」の両方で使う。
  # 手で動かしたあとも正しく出るよう、その場の顔ぶれで数える
  PostCheck = Struct.new(:staffs, :a_count, :count_ok, :a_ok, :caution_ok, :qualification_coverage, keyword_init: true) do
    def qualification_ok = qualification_coverage.all? { |req, count| count >= req.required_count }
    def all_ok = count_ok && a_ok && caution_ok && qualification_ok
  end

  def post_assignment_check(post)
    @post_assignment_checks ||= {}
    @post_assignment_checks[post.id] ||= begin
      staffs = (@assignments[post.id.to_s] || []).filter_map { |id| @staffs_by_id[id.to_i] }
      a_count = staffs.count { |s| @score_book.a_or_above?(s) }
      PostCheck.new(
        staffs: staffs,
        a_count: a_count,
        # 必要な時間のある配置場所(交代あり)は、その時間に交代で入る(ローテーションの人か、休憩中の人)ので、人数の不足として出さない。
        # 休憩中の人を出せる配置場所が無い日の交代ありの配置(その配置場所の人で交代する。Post#open_on?)は、一日中と同じに数える
        count_ok: staffs.size >= post.required_count.to_i || open_post_today?(post) || (timed_by_turns?(post) && !self_turns_post?(post)),
        a_ok: a_count >= post.min_a_count.to_i,
        # 重要な配置場所(を含む班)に D(要注意人物)の人が入ったとき
        caution_ok: important_posts_in_cluster(post).empty? || staffs.none? { |s| @score_book.caution?(s) },
        qualification_coverage: @qualification_book.coverage(@requirements_by_post.fetch(post.id, []), staffs)
      )
    end
  end

  # 配置場所の札の文言。何が足りないかを短く出す
  def post_status_label(post, check)
    return "足りている" if check.all_ok
    return "#{post.required_count.to_i - check.staffs.size}人足りない" unless check.count_ok
    return "資格者が足りない" unless check.qualification_ok
    return "A以上が足りない" unless check.a_ok

    # 残りは、重要な配置場所(を含むローテーション)に D(要注意人物)の人が入っているとき
    "要注意の人がいる"
  end

  # 重要な配置場所(を含むローテーション)のカードに D(要注意人物)の人が入っているときの一言。カードに残す
  # (手動で入れたときは上の帯でも知らせる。CautionPlacementAlert)。当てはまらなければ nil
  def important_member_caution_text(post, check)
    return if check.caution_ok || (names = caution_names(check.staffs)).nil?

    if post.important?
      "重要な配置場所に、要注意（D）の#{names}が入っています"
    else
      "重要な配置場所「#{important_posts_in_cluster(post).map(&:name).join('」「')}」のあるローテーションに、要注意（D）の#{names}が入っています"
    end
  end

  # 「気をつけること」の1行。places はその話の配置場所(押すとそのカードへ飛ぶ)。班全体の話は places が空
  CautionItem = Struct.new(:places, :text)

  # 「気をつけること」に出すものを全部集める。配置場所のカードに出ている知らせ(人数・資格・A以上・
  # 自動配置の知らせ・一緒にできない組み合わせ)と、班ごとの知らせ(重要な配置場所の D・休憩の見込み)。
  # 同じ文は1行にまとめ、どの配置場所の話かを並べる。posts は画面に並んでいる順
  def rotation_caution_items(posts, forecast)
    items = {}
    add = lambda do |text, post = nil|
      text = "#{text.to_s.strip.delete_suffix('。')}。"
      item = (items[text] ||= CautionItem.new([], text))
      item.places << post if post && !item.places.include?(post)
    end

    posts.each do |post|
      post_caution_texts(post, post_assignment_check(post)).each { |text| add.call(text, post) }
    end
    important_caution_texts(posts, forecast).each { |text| add.call(text) }
    ng_rotation_caution_texts(posts, forecast).each do |text, places|
      places.empty? ? add.call(text) : places.each { |post| add.call(text, post) }
    end
    rest_unit_caution_texts(posts, forecast).each { |text| add.call(text) }
    # 時間割で配置場所が空いている時間(休憩中の人が入る配置場所はカードの一言と同じ文。ローテーションの配置場所は PostGapBook)
    posts.each { |post| (note = open_post_gap_note(post)) && add.call(note, post) }
    gap_texts = PostGapBook.new(Current.work_date).texts_by_post
    posts.each { |post| (text = gap_texts[post]) && add.call(text, post) }
    # 出勤者が足りない(必要人数の合計に届かない)ことも、押す前の確認・作ったあとの知らせだけでなく、ここに残す
    add.call(shortage_message(@staff_shortage)) if @staff_shortage
    items.values
  end

  # 配置場所のカードに出ている知らせを、カードと同じ中身で(配置場所の名前は付けない)
  def post_caution_texts(post, check)
    # 特定時間の配置は名札で数えない(カードにも印を出さない)
    return [] if spot_post?(post)

    texts = []
    texts << "#{post.required_count.to_i - check.staffs.size}人足りません" unless check.count_ok
    check.qualification_coverage.each do |req, count|
      texts << "#{req.qualification.name}の資格者が足りません（必要 #{req.required_count}名・今 #{count}名）" if count < req.required_count
    end
    # 自動配置の知らせと同じ書き方にして、同じ中身を重ねない
    texts << "A以上が足りません（必要 #{post.min_a_count}人・今 #{check.a_count}人）" unless check.a_ok
    texts.concat(saved_assignment_warnings(post))
    texts.concat(ng_pair_caution_texts(check.staffs))
    texts
  end

  # 自動配置のときの知らせのうち、今の顔ぶれで数え直せる種類(A以上の不足)は、自動配置のあとに
  # 手動で動かすと数が古くなる。それは出さず、今の数で数えた知らせ(post_caution_texts)だけを出す
  # NGペアが同じローテーションに入った知らせも、手動で動かすと古くなるので、今の顔ぶれで数え直す(ng_rotation_caution_texts)
  RECOUNTED_WARNING_PREFIXES = [ "A以上が足りません", /\ANGペアの.+さんと.+さんが同じローテーション「/ ].freeze

  # 自動配置のときに残した知らせ(数え直せる種類を除く)。配置のカードと「気をつけること」の両方で使う
  def saved_assignment_warnings(post)
    Array(@assignment_notes&.dig(post.id.to_s, "warnings")).reject do |warning|
      RECOUNTED_WARNING_PREFIXES.any? { |prefix| warning.start_with?(prefix) }
    end
  end

  # 同じ配置場所に、一緒にできない組み合わせ(NGペア)の2人がいるとき。カードの赤い帯と同じ中身
  def ng_pair_caution_texts(staffs)
    @ng_pair_reasons ||= NgPair.all.to_h { |pair| [ [ pair.staff_id, pair.ng_staff_id ].sort, pair.reason ] }
    staffs.combination(2).filter_map do |a, b|
      key = [ a.id, b.id ].sort
      next unless @ng_pair_reasons.key?(key)

      reason = @ng_pair_reasons[key].presence
      "一緒にできない組み合わせ（#{a.name}さんと#{b.name}さん#{"・#{reason}" if reason}）が入っています"
    end
  end

  # 休憩回しが「ローテーションごと」の現場(Site の先頭)で、NGペアの2人が同じローテーションに(名札・休憩回しで)入るとき。
  # 自動では分けるが、分けられなかったときと、手動で名札を動かして同じローテーションに入れたとき(止めない)に出す。
  # 戻り値: [[文, その2人の名札がある配置場所], ...](休憩回しの人は配置場所に名札が無いので、配置場所に足さない)
  def ng_rotation_caution_texts(posts, forecast)
    return [] if Current.site.nil? || Current.site.shared_relief?

    @ng_pair_ids ||= NgPair.pluck(:staff_id, :ng_staff_id).map(&:sort).to_set
    return [] if @ng_pair_ids.empty?

    posts.group_by { |post| RotationScheduleGenerator.group_key_for(post, Current.work_date) }.flat_map do |key, cluster_posts|
      next [] unless RotationScheduleGenerator.rotation_key?(key)

      place_of = {}
      cluster_posts.each { |post| post_assignment_check(post).staffs.each { |staff| place_of[staff] ||= post } }
      members = place_of.keys
      members += forecast.standby_members_for(cluster_posts.first).map(&:first) if forecast && !forecast.shared_post?(cluster_posts.first)
      members.uniq.combination(2).filter_map do |a, b|
        next unless @ng_pair_ids.include?([ a.id, b.id ].sort)

        [ StaffAllocator.ng_in_rotation_warning(a, b, key.last), [ place_of[a], place_of[b] ].compact.uniq ]
      end
    end
  end

  # 班ごとの休憩の見込みで、休憩が入らないもの
  def rest_unit_caution_texts(posts, forecast)
    return [] unless forecast

    posts.filter_map { |post| forecast.for_post(post) }.uniq(&:object_id).filter_map do |unit|
      # 必要な時間の外はほかの配置場所の交代・休憩回しに入る交代なしの配置は、休憩はその班の休憩回しで入るので出さない
      # (RotationScheduleGenerator の先頭の「交代なしの配置の必要な時間の外」)
      if unit.fixed && unit.lent
        nil
      elsif unit.fixed
        "「#{unit.label}」は交代なしの配置です。休憩は、配置場所の登録で「休憩の時間」を決めます（決めないと休憩0分）"
      elsif unit.no_relief?
        "「#{unit.label}」は交代がなく、休憩が0になります"
      end
    end
  end

  # 必要な時間のある、交代ありの配置場所か(その時間に交代で人が入る。Post の先頭の「必要な時間」)
  def timed_by_turns?(post) = !post.all_day? && post.rotation_type_on(Current.work_date) != "fixed"

  # ローテーションの中の、特定時間の配置か(必要な時間が、そのローテーションの始業〜終業の50%以下。Post#spot?)。
  # その時間の休憩中のスタッフが入るので、名札の欄を出さず、名札で数えない
  def spot_post?(post) = post.respond_to?(:spot?) && post.spot?

  # 特定時間の配置と、ローテーションに入っていない時間だけの配置場所に、だれが入るかの一言
  def spot_post_note = "この時間の休憩中のスタッフが配置されます。"

  # どこにも組み込まない必要な時間のある配置場所で、休憩中の人が入るものか(Post#open_on?。その日の数えは画面ごとに1回)
  def open_post_today?(post)
    @open_sources_today ||= Post.open_sources(Current.work_date)
    post.open_on?(Current.work_date, sources: @open_sources_today)
  end

  # 必要な時間のある交代ありの配置で、休憩中の人を出せる配置場所が無い日のため、その配置場所の人で交代するものか
  # (Post の先頭の「必要な時間」の (B)。作り手の決め 2026-12-11)
  def self_turns_post?(post)
    timed_by_turns?(post) && post.cycle_code_on(Current.work_date).nil? && !open_post_today?(post)
  end

  # 必要な時間のある配置場所に、だれが入るかの一言(配置のカード)。一日中の配置場所・交代なしの配置は nil。
  # 1コマ以内の配置場所(Post#short_on?)で休憩中の人が入るものは、交代なしの配置でも出す(Post の先頭の「必要な時間」の (D))
  def timed_post_note(post)
    return "#{post.need_label}は短い配置なので、#{spot_post_note}" if open_post_today?(post) && post.short_on?(Current.work_date)
    return unless timed_by_turns?(post)

    if self_turns_post?(post)
      "#{post.need_label}は、この配置場所のスタッフが交代で入ります（ほかの時間は休憩）"
    elsif open_post_today?(post) || spot_post?(post)
      spot_post_note
    else
      "#{post.need_label}は、ローテーションの人が交代で入ります"
    end
  end

  # どこにも組み込まない必要な時間のある配置場所で、時間割で人が入らなかった時間(OpenPostFiller.gaps)の一言
  def open_post_gap_note(post)
    return unless open_post_today?(post)

    @open_post_gaps ||= OpenPostFiller.gaps(Current.work_date).group_by(&:first)
    ranges = Array(@open_post_gaps[post]).map { |_, from, to| "#{ShiftClock.label(from)}〜#{ShiftClock.label(to)}" }
    "時間割では、#{ranges.join("・")} は休憩中の人がいないため空いています" if ranges.any?
  end

  # 配置場所の条件と、今の顔ぶれでの数(配置のカードの下の行)
  def post_condition_summary(post, check)
    parts = [ timed_by_turns?(post) || open_post_today?(post) ? "必要 #{post.required_count}人（#{post.need_label}）" : "必要 #{post.required_count}人（今 #{check.staffs.size}人）" ]
    parts << "A以上 #{post.min_a_count}人（今 #{check.a_count}人）" if post.min_a_count.to_i.positive?
    parts.join("・")
  end

  # その配置場所と同じ班(その日の回り方)の重要な配置場所。班の全員が班の持ち場を交代で回るので、
  # 重要な配置場所を1つでも含む班は、班全体を D の人を入れない所として見る
  def important_posts_in_cluster(post)
    @important_posts_by_key ||= @posts.group_by { |p| RotationScheduleGenerator.group_key_for(p, Current.work_date) }
      .transform_values { |ps| ps.select(&:important?) }
    @important_posts_by_key.fetch(RotationScheduleGenerator.group_key_for(post, Current.work_date), [])
  end

  # 重要な配置場所のある班に、D(要注意人物)の人が(持ち場・待機・休憩回しで)入るときの知らせ
  def important_caution_texts(posts, forecast)
    texts = posts.group_by { |post| RotationScheduleGenerator.group_key_for(post, Current.work_date) }.filter_map do |key, cluster_posts|
      important = cluster_posts.select(&:important?)
      next if important.empty?

      members = cluster_posts.flat_map { |post| post_assignment_check(post).staffs }
      members += forecast.standby_members_for(cluster_posts.first).map(&:first) if forecast && !forecast.shared_post?(cluster_posts.first)
      names = caution_names(members)
      next if names.nil?

      if cluster_posts.size == 1
        "「#{important.first.name}」は重要な配置場所ですが、要注意（D）の#{names}が入ります。"
      else
        "「#{key.last}」のローテーションには重要な配置場所「#{important.map(&:name).join('」「')}」があり、要注意（D）の#{names}が交代で入ります。"
      end
    end

    # 班をまたぐ休憩回しの人は、共有する班の持ち場をすべて回る
    if forecast&.shared?
      shared_important = posts.select { |post| post.important? && forecast.shared_post?(post) }
      relievers = (@standby_ids || @work_day.unassigned_staff_ids).filter_map { |id| @staffs_by_id[id.to_i] }
        .select { |staff| (destination = forecast.destination_for(staff)) && destination.kind == :shared }
      names = caution_names(relievers)
      if shared_important.any? && names
        texts << "休憩回しを共有するまとまりには重要な配置場所「#{shared_important.map(&:name).join('」「')}」があり、要注意（D）の#{names}が休憩回しで入ります。"
      end
    end
    texts
  end

  def caution_names(staffs)
    staffs.uniq.select { |staff| @score_book.caution?(staff) }.map { |staff| "#{staff.name}さん" }.join("、").presence
  end

  # 休憩回しを共有するまとまり(すべての配置場所に入る日)の休憩回しの人の行き先。まとまりはコマの刻みごとに
  # 分かれることがあり、どのまとまりに入るかは見込みに出ないので、2つ以上あるときは「か」で並べる
  #   bundles: [["A", "B", "正門"], ["C", "D"]] (まとまりごとのローテーション名・交代ありの配置の配置場所名)
  def shared_relief_destination(bundles)
    words = relief_bundle_words(bundles)
    return "休憩回し" if words.empty?

    "休憩回し（#{words.join("か")}の休憩に入る）"
  end

  # まとまりごとの名前を「「A」「B」」の形に。4つ以上は「「A」「B」ほかNつ」と縮める
  def relief_bundle_words(bundles)
    bundles.reject(&:empty?).map do |names|
      shown = names.size > 3 ? names.first(2) : names
      shown.map { |name| "「#{name}」" }.join + (names.size > 3 ? "ほか#{names.size - 2}つ" : "")
    end
  end
end
