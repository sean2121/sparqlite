# sparqlite

An interactive SPARQL shell for local RDF files, in the spirit of sqlite3 and irb.

![A sparq session: completing a query, its result table, and an unknown-prefix error](demo.gif)

sparqlite opens a Turtle file and drops you into a SPARQL prompt — no server,
no configuration. Queries are syntax-highlighted as you type, and keywords,
variables, and the terms in your data are completed. Prefixes declared in the
file are available automatically, results are printed as aligned tables, and
history is kept across sessions.

```
$ sparqlite example.ttl
sparql> SELECT ?film WHERE { :ArnoldSchwarzenegger :starredIn ?film };
film
--------------
:TheTerminator
:Commando
:Predator
:TotalRecall
```

## Installation

```
gem install sparqlite
```

## Usage

```
sparqlite FILE...
```

The same command is also installed under the shorter name `sparq`.

Several files are loaded into one graph and queried together, for example
`sparq people.ttl films.ttl` or `sparq data/*.ttl`. When files declare the
same prefix differently, the first file given wins. A `FILE` may also be an
`http://` or `https://` URL of an RDF file.

- End a statement with `;`. A statement may span several lines.
- Press Tab to complete keywords, `?variables` already used in the statement,
  and prefixed names found in the data.
- Every prefix in the file is declared for you, and so are `rdf:`, `rdfs:`,
  `owl:`, `xsd:` and the common vocabularies known to
  [rdf-vocab](https://github.com/ruby-rdf/rdf-vocab) (`foaf:`, `schema:`,
  `skos:`, `dc:`, ...), so queries usually need no `PREFIX` lines. A prefix
  declared in the file wins over a built-in one of the same name.
- A prefix that is declared nowhere is reported as `unknown prefix: ...`
  instead of silently matching nothing. Add a `PREFIX` line to the query to
  use one.
- Type `.exit` or press Ctrl-D to quit.
- History is saved to `~/.sparql_history`.
- Colors are turned off when the output is not a terminal or `NO_COLOR` is set.

## License

[MIT](LICENSE)
