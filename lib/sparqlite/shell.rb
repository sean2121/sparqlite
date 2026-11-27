require 'rdf/turtle'
require 'rdf/vocab'
require 'sparql'
require 'reline'

module Sparqlite
  # An interactive SPARQL prompt over one RDF file.
  class Shell
    # Always available, so common vocabularies (foaf:, schema:, skos:, ...)
    # work without a declaration. Prefixes declared in the data file take
    # precedence over these.
    DEFAULT_PREFIXES = {
      'rdf' => 'http://www.w3.org/1999/02/22-rdf-syntax-ns#',
      'rdfs' => 'http://www.w3.org/2000/01/rdf-schema#',
      'owl' => 'http://www.w3.org/2002/07/owl#',
      'xsd' => 'http://www.w3.org/2001/XMLSchema#'
    }.merge(RDF::Vocab::VOCABS.to_h { |name, vocab| [name.to_s, vocab[:uri]] }) { |_, ours, _| ours }.freeze

    KEYWORDS = %w[
      SELECT DISTINCT REDUCED CONSTRUCT DESCRIBE ASK FROM NAMED WHERE
      OPTIONAL UNION MINUS GRAPH SERVICE FILTER BIND VALUES AS
      GROUP ORDER BY ASC DESC HAVING LIMIT OFFSET
      NOT EXISTS IN UNDEF PREFIX BASE
      COUNT SUM MIN MAX AVG SAMPLE GROUP_CONCAT SEPARATOR
      STR LANG LANGMATCHES DATATYPE BOUND IRI URI BNODE
      ISIRI ISURI ISBLANK ISLITERAL ISNUMERIC SAMETERM
      REGEX REPLACE CONCAT CONTAINS STRSTARTS STRENDS STRLEN SUBSTR
      UCASE LCASE COALESCE IF
    ].freeze

    # Colors follow irb where the token kinds overlap (keywords green,
    # strings red, numbers bold blue).
    STYLES = {
      keyword: '32',
      variable: '36',
      iri: '34;4',
      pname: '33',
      string: '31',
      number: '34;1',
      comment: '90',
      header: '1'
    }.freeze

    # One alternative per token kind. The IRI comes before the comment so a
    # "#" inside <...> is not taken as a comment start.
    TOKEN = /
      (?<iri><[^<>\s]*>) |
      (?<comment>\#.*) |
      (?<string>"(?:[^"\\\n]|\\.)*"?|'(?:[^'\\\n]|\\.)*'?) |
      (?<variable>[?$]\w+) |
      (?<pname>(?:[A-Za-z_][\w-]*)?:[\w-]*) |
      (?<number>\b\d+(?:\.\d+)?\b) |
      (?<word>[A-Za-z_]\w*)
    /x

    HISTORY_FILE = File.expand_path('~/.sparql_history')
    HISTORY_MAX = 1000

    # All files are loaded into one graph. Blank nodes stay separate per
    # file even when two files use the same label.
    def initialize(paths)
      @prefixes = {}
      @graph = RDF::Graph.new
      Array(paths).each do |path|
        RDF::Reader.open(path) do |reader|
          @graph << reader
          # The empty prefix (":") is stored under nil. When files disagree
          # on a prefix, the first file given wins.
          reader.prefixes.each { |name, ns| @prefixes[name.to_s] ||= ns.to_s }
        end
      end
      # The files' prefixes come first so they win, both by name and when
      # two prefixes share a namespace.
      @prefixes = @prefixes.merge(DEFAULT_PREFIXES) { |_, from_file, _| from_file }
      # Longest namespace first, for format_term.
      @namespaces = @prefixes.each_with_index.sort_by { |(_, ns), i| [-ns.length, i] }.map(&:first)
      @terms = (graph_terms + @prefixes.keys.map { |name| "#{name}:" } + ['a']).uniq.sort
      @buffer = ''
      # No escape codes when piped to a file or another command.
      @color = $stdout.tty? && !ENV.key?('NO_COLOR')
    end

    def start
      setup_reline
      load_history
      # History is managed by hand (second argument false) so that
      # continuation lines are not stored one by one.
      while (line = Reline.readline(@buffer.empty? ? 'sparql> ' : '   ...> ', false))
        if @buffer.empty?
          break if line.strip == '.exit'
          next if line.strip.empty?
        end

        @buffer << line << "\n"
        next unless complete?(@buffer)

        history_entries(@buffer).each { |entry| remember(entry) }
        run(@buffer.rstrip.chomp(';'))
        @buffer = ''
      end
    ensure
      save_history
    end

    private

    # Render a term the way it would be typed in a query.
    def format_term(term)
      return '' if term.nil?
      return term.to_s unless term.is_a?(RDF::URI)

      uri = term.to_s
      # Prefer the longest matching namespace.
      @namespaces.each do |name, ns|
        next unless uri.start_with?(ns)

        local = uri.delete_prefix(ns)
        return "#{name}:#{local}" if local.match?(/\A[\w-]*\z/)
      end
      "<#{uri}>"
    end

    def paint(text, style)
      return text unless @color && style && !text.empty?

      "\e[#{STYLES.fetch(style)}m#{text}\e[0m"
    end

    def term_style(term)
      case term
      when RDF::URI then format_term(term).start_with?('<') ? :iri : :pname
      when RDF::Literal then term.is_a?(RDF::Literal::Numeric) ? :number : :string
      end
    end

    def highlight(input)
      input.gsub(TOKEN) do |token|
        kind = $~.named_captures.find { |_, v| v }.first.to_sym
        if kind == :word
          known = KEYWORDS.include?(token.upcase) || %w[a true false].include?(token)
          kind = known ? :keyword : nil
        end
        paint(token, kind)
      end
    end

    # Print rows of RDF terms like sqlite3's ".mode column" with ".headers on".
    def print_table(headers, rows)
      # "SELECT *" with no solutions has no variables to show.
      return if headers.empty?

      texts = rows.map { |r| r.map { |t| format_term(t) } }
      widths = headers.each_index.map do |i|
        ([headers[i]] + texts.map { |r| r[i] }).map(&:length).max
      end
      # Pad by the visible width; the escape codes must not count.
      line = lambda do |cells, styles|
        cells.each_with_index.map { |c, i| paint(c, styles[i]) + ' ' * (widths[i] - c.length) }
             .join('  ').rstrip
      end

      puts line.call(headers, headers.map { :header })
      puts widths.map { |w| '-' * w }.join('  ')
      rows.each_with_index { |r, i| puts line.call(texts[i], r.map { |t| term_style(t) }) }
    end

    def print_result(result)
      case result
      when RDF::Query::Solutions
        names = result.variable_names
        print_table(names.map(&:to_s), result.map { |s| names.map { |n| s[n] } })
      when RDF::Enumerable
        # CONSTRUCT / DESCRIBE return a graph.
        print_table(%w[subject predicate object], result.map { |st| [st.subject, st.predicate, st.object] })
      else
        # ASK returns true / false.
        puts paint(result.to_s, :keyword)
      end
    end

    # A statement ends with ";" outside of any { } block, so the ";" used
    # inside triple patterns does not terminate it.
    def complete?(buffer)
      buffer.rstrip.end_with?(';') && buffer.count('{') == buffer.count('}')
    end

    # Prefixes the query uses and the ones it declares itself. "_:" is a
    # blank node label, not a prefix.
    def query_prefixes(query)
      used = []
      declared = []
      after_prefix = false
      query.scan(TOKEN) do
        match = $~
        (after_prefix ? declared : used) << match[:pname].split(':', 2).first if match[:pname]
        after_prefix = match[:word]&.casecmp?('PREFIX') || false
      end
      [(used - declared - ['_']).uniq, declared]
    end

    def run(query)
      used, = query_prefixes(query)
      # The engine silently matches nothing for an undeclared prefix, which
      # looks like missing data, so reject it here.
      unknown = used - @prefixes.keys
      return puts("unknown prefix: #{unknown.map { |name| "#{name}:" }.join(', ')}") unless unknown.empty?

      # Declare only what the query uses, on the query's first line so the
      # line numbers in error messages match what was typed.
      header = used.map { |name| "PREFIX #{name}: <#{@prefixes[name]}> " }.join
      print_result(SPARQL.execute("#{header}#{query}", @graph))
    rescue StandardError, SPARQL::MalformedQuery => e
      # MalformedQuery does not inherit from StandardError.
      puts e.message
    end

    # Every IRI in the data that can be written as a prefixed name.
    def graph_terms
      @graph.each_statement.flat_map(&:to_a).grep(RDF::URI).uniq
            .map { |t| format_term(t) }.reject { |t| t.start_with?('<') }
    end

    def setup_reline
      # Show candidates in a dropdown while typing, as irb does.
      Reline.autocompletion = true
      # ":" and "?" must stay inside a word, so set the break characters explicitly.
      Reline.completer_word_break_characters = " \t\n{}()[];,|/^!"
      Reline.completion_proc = ->(word) { candidates(word) }
      # Color the line being edited, as irb does.
      Reline.output_modifier_proc = ->(output, complete:) { highlight(output) }
    end

    def candidates(word)
      if word.start_with?('?')
        # Variables already typed in this statement; the word under the
        # cursor is not a candidate for itself.
        seen = "#{@buffer}#{Reline.line_buffer}".scan(/\?\w+/).uniq - [word]
        return seen.select { |v| v.start_with?(word) }
      end
      return ['.exit'] if word.start_with?('.')

      # Keywords follow the case being typed.
      keywords = KEYWORDS.select { |k| k.start_with?(word.upcase) }
      keywords = keywords.map(&:downcase) if word.match?(/\A[a-z]/)
      keywords + @terms.select { |t| t.start_with?(word) }
    end

    # History entries for a finished statement. A multi-line statement becomes
    # one entry so a single Up brings back the whole query, as in bash.
    def history_entries(statement)
      lines = statement.lines.map(&:strip).reject(&:empty?)
      # A "#" comment would swallow the rest of a joined line, so keep such
      # statements line by line. "#" inside <...> is part of an IRI.
      return lines if lines.any? { |l| l.gsub(/<[^>]*>/, '').include?('#') }

      [lines.join(' ')]
    end

    def remember(entry)
      # Skip immediate repeats.
      Reline::HISTORY << entry unless Reline::HISTORY.to_a.last == entry
    end

    def load_history
      return unless File.exist?(HISTORY_FILE)

      File.readlines(HISTORY_FILE, chomp: true).each { |entry| Reline::HISTORY << entry }
    end

    def save_history
      File.write(HISTORY_FILE, Reline::HISTORY.to_a.last(HISTORY_MAX).map { |e| "#{e}\n" }.join)
    end
  end
end
