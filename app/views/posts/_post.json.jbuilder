json.extract! post, :id, :name, :required_count, :important, :min_a_count, :notes, :created_at, :updated_at
json.url post_url(post, format: :json)
