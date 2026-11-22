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
        count_ok: staffs.size >= post.required_count.to_i,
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

    "任せ方を確かめる"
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
    rest_unit_caution_texts(posts, forecast).each { |text| add.call(text) }
    items.values
  end

  # 配置場所のカードに出ている知らせを、カードと同じ中身で(配置場所の名前は付けない)
  def post_caution_texts(post, check)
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
  RECOUNTED_WARNING_PREFIXES = [ "A以上が足りません" ].freeze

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

  # 班ごとの休憩の見込みで、休憩が入らないもの
  def rest_unit_caution_texts(posts, forecast)
    return [] unless forecast

    posts.filter_map { |post| forecast.for_post(post) }.uniq(&:object_id).filter_map do |unit|
      if unit.fixed
        "「#{unit.label}」は交代なしの配置なので、休憩は時間割の画面で入れてください"
      elsif unit.no_relief?
        "「#{unit.label}」は交代がなく、休憩が0になります"
      end
    end
  end

  # 配置場所の条件と、今の顔ぶれでの数(配置のカードの下の行)
  def post_condition_summary(post, check)
    parts = [ "必要 #{post.required_count}人（今 #{check.staffs.size}人）" ]
    parts << "A以上 #{post.min_a_count}人（今 #{check.a_count}人）" if post.min_a_count.to_i.positive?
    parts.join("・")
  end

  # その配置場所と同じ班(その日の回り方)の重要な配置場所。班の全員が班の持ち場を交代で回るので、
  # 重要な配置場所を1つでも含む班は、班全体を D の人を入れない所として見る
  def important_posts_in_cluster(post)
    # 「配置場所は固定」の班は持ち場の人が動かないので、その配置場所が重要なときだけ
    return (post.important? ? [ post ] : []) if @rest_forecast&.stay_post?(post)

    @important_posts_by_key ||= @posts.group_by { |p| RotationScheduleGenerator.group_key_for(p, Current.work_date) }
      .transform_values { |ps| ps.select(&:important?) }
    @important_posts_by_key.fetch(RotationScheduleGenerator.group_key_for(post, Current.work_date), [])
  end

  # 重要な配置場所のある班に、D(要注意人物)の人が(持ち場・待機・休憩回しで)入るときの知らせ
  def important_caution_texts(posts, forecast)
    texts = posts.group_by { |post| RotationScheduleGenerator.group_key_for(post, Current.work_date) }.filter_map do |key, cluster_posts|
      important = cluster_posts.select(&:important?)
      next if important.empty?

      # 「配置場所は固定」の班は持ち場の人が動かないので、重要な配置場所にいる人だけを数える
      # (休憩回しで入る人は、下の stay_caution_texts で知らせる)
      if forecast&.stay_post?(cluster_posts.first)
        names = caution_names(important.flat_map { |post| post_assignment_check(post).staffs })
        next if names.nil?

        next "「#{key.last}」のローテーション（配置場所は固定）の重要な配置場所「#{important.map(&:name).join('」「')}」に、要注意（D）の#{names}が入ります。"
      end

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
      # 「配置場所は固定」の班と、その休憩回しの人は下で別に知らせる
      shared_important = posts.select { |post| post.important? && forecast.shared_post?(post) && !forecast.stay_post?(post) }
      relievers = @work_day.unassigned_staff_ids.filter_map { |id| @staffs_by_id[id.to_i] }
        .select { |staff| (destination = forecast.destination_for(staff)) && destination.kind == :shared && !destination.stay }
      names = caution_names(relievers)
      if shared_important.any? && names
        texts << "休憩回しを共有するまとまりには重要な配置場所「#{shared_important.map(&:name).join('」「')}」があり、要注意（D）の#{names}が休憩回しで入ります。"
      end
    end
    # 「配置場所は固定」の班の休憩回しに D の人が入るとき
    texts.concat(forecast.stay_caution_texts) if forecast&.stay?
    texts
  end

  def caution_names(staffs)
    staffs.uniq.select { |staff| @score_book.caution?(staff) }.map { |staff| "#{staff.name}さん" }.join("、").presence
  end

  # 「配置場所は固定」の班の休憩回しの人の行き先。休憩回しは、刻みのそろう②の班どうしの
  # まとまり(RestForecast の stay のまとまり)を回る。どのまとまりに入るかは見込みに出ないので、
  # まとまりが2つ以上あるときは「か」で並べる。班が多いときは「ほかN班」と縮める
  #   bundles: [["D", "E", "F"], ["G", "H"]] (まとまりごとの班名)
  def stay_relief_destination(bundles)
    words = relief_bundle_words(bundles)
    return "休憩回し（配置場所は固定のローテーション）" if words.empty?

    "休憩回し（#{words.join("か")}に順に入る）"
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
