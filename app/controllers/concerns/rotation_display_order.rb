# 時間割の表(班ごと)を、自動配置の画面と同じ順に並べる。
# 自動配置の画面の並び: その日に必要な配置場所を登録した順に見て、
#   1. 班で回す班(その班の配置場所のうち、いちばん先に登録した場所の順)
#   2. 交代ありの配置・交代なしの配置(登録した順)
# 時間割の画面(全部の班)と、スタッフ向けの共有画面で使う。
# その日に必要でなくなった配置場所の表(過去の日など)は、いちばん後ろに登録した順で並べる
module RotationDisplayOrder
  extend ActiveSupport::Concern

  private

  def sort_groups_like_rotation(groups, date)
    # 並べるだけなので、基本の配置場所を埋めない読み方にする(ログインなしの共有リンクの GET で書き込まない)
    posts = Post.for_rotation.activated_on(date).includes(:post_activations).order(:id).to_a
    group_codes = posts.filter_map { |post| post.cycle_code_on(date) }.uniq
    single_post_ids = posts.reject { |post| post.cycle_code_on(date) }.map(&:id)
    post_ids_by_group = RotationGroupPost.where(rotation_group_id: groups.map(&:id)).group_by(&:rotation_group_id)
                                         .transform_values { |links| links.map(&:post_id) }

    groups.sort_by.with_index do |group, i|
      post_ids = post_ids_by_group.fetch(group.id, [])
      if group.multi_post? && (index = group_codes.index(group.name))
        [ 0, index, i ]
      elsif !group.multi_post? && (index = post_ids.filter_map { |id| single_post_ids.index(id) }.min)
        [ 1, index, i ]
      else
        [ 2, post_ids.min || Float::INFINITY, i ]
      end
    end
  end
end
