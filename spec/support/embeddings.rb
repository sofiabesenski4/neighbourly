# Specs never call the embedding service. Every embedding is the same fixed
# vector, unless a spec stubs it otherwise, as when the service fails. The
# embedder's own spec opts out with :real_embedder.
RSpec.configure do |config|
  config.before do |example|
    next if example.metadata[:real_embedder]

    allow(ContentPipeline::Embedder).to receive(:embed).and_return(Array.new(ContentPipeline::Embedder::DIMENSIONS, 0.0))
  end
end
