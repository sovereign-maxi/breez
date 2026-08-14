ExUnit.start(exclude: [:integration, :scenario])

# Start Faker
{:ok, _} = Application.ensure_all_started(:faker)
