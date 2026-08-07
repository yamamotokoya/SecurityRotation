json.extract! post, :id, :name, :required_count, :min_score, :notes, :created_at, :updated_at
json.url post_url(post, format: :json)
