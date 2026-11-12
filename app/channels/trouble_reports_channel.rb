# トラブル報告の画面が受け取る「画面を新しくして」の合図(TroubleReport の先頭)。
#
# 画面には turbo_stream_from(署名つきの配り先の名前)を置く。署名だけでは、昔もらった名前を
# 使い回せてしまうので、受け取りを始める前に、ログインしている本人がその配り先を見てよいかを確かめる:
# - 会社が法人プラン・complimentary であること
# - 会社の分の配り先は、その会社の管理者だけ
# - 現場の分の配り先は、その現場を使える人(管理者と、その現場の責任者)だけ
# ほかの会社の配り先は、署名が正しくても受け取れない。配るのは合図だけで、中身は各自の権限で取り直す
class TroubleReportsChannel < Turbo::StreamsChannel
  def subscribed
    stream_name = verified_stream_name_from_params
    if stream_name && allowed_stream_names.include?(stream_name)
      stream_from stream_name
    else
      reject
    end
  end

  private

  def allowed_stream_names
    user = current_user
    return [] unless user&.organization&.trouble_reports?

    streams = user.accessible_sites.map { |site| TroubleReport.stream_for_site(site) }
    streams << TroubleReport.stream_for_organization(user.organization) if user.admin?
    streams.map { |streamables| self.class.send(:stream_name_from, streamables) }
  end
end
