# スマホで撮影した名簿の写真から、Claude(Vision)を使って
# 「社員番号・氏名・所属先」を構造化データとして読み取るサービス。
#
# 読み取り精度はCSV取込より落ちるため、ここでは保存は行わない。
# 結果は確認画面(StaffsController#photo_extract -> photo_confirm)で
# 人間が内容を確認・修正してから Staff.upsert_from_roster_row! に渡す。
#
# いまは使わない機能として止めている(画面にも出さない)。使うときは環境変数
# STAFF_PHOTO_IMPORT_ENABLED を付ける。写真を海外の AI サービス(Anthropic)に送るので、
# 使い始める前にプライバシーポリシーの「外部のサービスへの預け入れ」に書き足すこと。
class StaffPhotoExtractor
  class UnsupportedImageError < StandardError; end

  def self.enabled? = ENV["STAFF_PHOTO_IMPORT_ENABLED"].present?

  SUPPORTED_CONTENT_TYPES = %w[image/jpeg image/png image/webp image/gif].freeze

  # 読み取り精度を上げたい場合は環境変数で claude-opus-5 などに切り替え可能
  MODEL = ENV.fetch("STAFF_PHOTO_IMPORT_MODEL", "claude-sonnet-5")

  RESPONSE_SCHEMA = {
    type: "object",
    additionalProperties: false,
    required: %w[staffs],
    properties: {
      staffs: {
        type: "array",
        items: {
          type: "object",
          additionalProperties: false,
          required: %w[employee_number name branch_name],
          properties: {
            employee_number: { anyOf: [ { type: "string" }, { type: "null" } ] },
            name:             { anyOf: [ { type: "string" }, { type: "null" } ] },
            branch_name:      { anyOf: [ { type: "string" }, { type: "null" } ] }
          }
        }
      }
    }
  }.freeze

  PROMPT = <<~PROMPT.freeze
    これは警備員/派遣スタッフの名簿を撮影した写真です。
    表または箇条書きになっている行それぞれから、次の3項目を抽出してください。

    - employee_number: 社員番号（社員コード）
    - name: 氏名
    - branch_name: 所属先（支社名・配属先など）

    ルール:
    - 写真に実際に写っている行だけを対象にし、存在しない人物を作らないこと
    - ある項目が写真から読み取れない・欠けている場合は null にすること（推測で埋めないこと）
    - 数字やカタカナ・漢字の誤読に注意し、写っている通りに書き起こすこと
  PROMPT

  def initialize(uploaded_file)
    @uploaded_file = uploaded_file
  end

  # @return [Array<Hash>] 例: [{ "employee_number" => "1001", "name" => "山田太郎", "branch_name" => "東京本社" }, ...]
  def call
    media_type = @uploaded_file.content_type
    raise UnsupportedImageError unless SUPPORTED_CONTENT_TYPES.include?(media_type)

    image_data = Base64.strict_encode64(@uploaded_file.read)

    response = client.messages.create(
      model: MODEL,
      max_tokens: 4096,
      output_config: { format: { type: "json_schema", schema: RESPONSE_SCHEMA } },
      messages: [
        {
          role: "user",
          content: [
            { type: "image", source: { type: "base64", media_type: media_type, data: image_data } },
            { type: "text", text: PROMPT }
          ]
        }
      ]
    )

    text_block = response.content.find { |block| block.type == :text }
    return [] if text_block.nil?

    JSON.parse(text_block.text)["staffs"] || []
  end

  private

  def client
    @client ||= Anthropic::Client.new
  end
end
