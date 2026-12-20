# Search answer endpoint: reference contract

What a server behind `search.answerUrl` (or the legacy `searchAnswerUrl`)
must do. The client doesn't care what produces the answer: a model, a
rules engine or a fixed list all work. The normative schema is
`#/$defs/searchAnswer` in [`manifest.schema.json`](manifest.schema.json).

## Request

```
GET <answerUrl>?q=movies%20like%20Whiplash&userId=<id>&page=home&device=tv&kids=false
Accept: application/json
```

or, with `"method": "POST"`:

```
POST <answerUrl>
Content-Type: application/json

{"q": "movies like Whiplash", "userId": "<id>",
 "context": {"page": "home", "device": "tv", "kids": false}}
```

- `q`: the query, trimmed, at least `minChars` long. Empty only for
  `suggestionsUrl`.
- `page`: the manifest page the user came from (absent when none).
- `device`: `tv`, `mobile` or `desktop`.
- `kids`: Kids Mode is on. Answer with what a child may see.
- A relative URL is on the media server and gets the user's Jellyfin auth
  headers. Any other origin gets no token, so authenticate it some other way
  or keep it on the media server (e.g. a plugin route or reverse proxy path).

The client debounces typing, cancels requests a newer query makes stale, and
caches answers per query for `cacheSeconds`. A request may be dropped (closed
connection) at any time. Past `timeoutMs` (default 15 s) the client gives up
and shows stock results only. Answer within about 4 s.

## Response

`200` with JSON. Anything else counts as "no answer"; stock results still show.

```json
{
  "rev": "2026-12-20.1",
  "sections": [
    {"type": "answer", "text": "If you liked Whiplash's intensity, try these."},
    {"type": "row", "title": "In your library", "itemIds": ["<jellyfin item id>", "…"]},
    {"type": "row", "title": "Not in the library", "tmdb": [
      {"id": 152601, "mediaType": "movie", "title": "Her", "year": 2013,
       "poster": "https://image.tmdb.org/t/p/w342/….jpg",
       "action": {"type": "endpoint", "url": "/Curator/Request",
                  "body": {"tmdb": 152601, "mediaType": "movie"},
                  "label": "Requested"}}
    ]},
    {"type": "chips", "items": [
      {"label": "Only dramas", "q": "dramas like Whiplash"},
      {"label": "Music movies", "q": "movies about musicians"}
    ]}
  ]
}
```

Rules:

- Sections render in order. Unknown `type`s are skipped, so new ones can be
  added without breaking old clients.
- `itemIds` must be ids of the asking user's library. Ids the library
  doesn't return for that user (missing, parental block) are left out.
- `tmdb` cards show only what you send (`title`, `year` or `subtitle`,
  `poster` as a full URL). Without an `action` on the card or the row, a card
  opens the stock request page; such cards are hidden in Kids Mode.
- Actions: `play` / `openItem` `{itemId}`, `openPage` `{page}`, `openUrl`
  `{url}` (http/https), `launch` `{url, package}`, `endpoint` `{url, method,
  body, label}`, `search` `{q}`, `request` `{tmdb, mediaType}`.
- An `endpoint` action's reply may be `{"message": "…"}`, which the client
  shows as a confirmation.
- Return `{"sections": []}` when you have nothing to add (e.g. the query is
  plainly a title the stock search already found).
- The slice 1 shape `{"rows": [{"title", "itemIds", "tmdb"}]}` is accepted.

## Suggestions

`search.suggestionsUrl` is asked once when Search opens, with `q` empty and
the same parameters. Only its `chips` sections are used; they replace the
manifest's `search.suggestions`. It may be the same URL as `answerUrl`.

## Sketch

```python
# Any HTTP stack works; this shows the shape only.
def search_answer(q, user_id, page=None, device="tv", kids=False):
    if not q:
        return {"sections": [{"type": "chips", "items": [
            {"label": "Something funny tonight", "q": "something funny for tonight"}]}]}
    picks = recommend(q, user_id, kids=kids)   # your agent: library ids + outside titles
    return {"rev": picks.rev, "sections": [
        {"type": "answer", "text": picks.summary},
        {"type": "row", "title": "In your library", "itemIds": picks.library_ids},
        {"type": "row", "title": "Not in the library", "tmdb": picks.outside},
    ]}
```
