require_relative 'lib/sparqlite/version'

Gem::Specification.new do |spec|
  spec.name = 'sparqlite'
  spec.version = Sparqlite::VERSION
  spec.authors = ['Shoji Tokunaga']

  spec.summary = 'An interactive SPARQL shell for local RDF files, in the spirit of sqlite3 and irb.'
  spec.description = <<~DESC
    sparqlite opens a Turtle file and drops you into a SPARQL prompt with no
    server and no configuration. Queries are syntax-highlighted as you type,
    and keywords, variables, and the terms in your data are completed.
  DESC
  spec.homepage = 'https://github.com/sean2121/sparqlite'
  spec.license = 'MIT'
  spec.metadata = {
    'source_code_uri' => spec.homepage,
    'bug_tracker_uri' => "#{spec.homepage}/issues"
  }
  spec.required_ruby_version = '>= 3.0'

  spec.files = Dir['lib/**/*.rb', 'exe/*', 'README.md', 'LICENSE']
  spec.bindir = 'exe'
  spec.executables = %w[sparqlite sparq]

  spec.add_dependency 'rdf-turtle', '~> 3.3'
  spec.add_dependency 'rdf-vocab', '~> 3.3'
  spec.add_dependency 'reline', '~> 0.3'
  spec.add_dependency 'sparql', '~> 3.3'
end
