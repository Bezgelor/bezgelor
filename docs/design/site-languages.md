# Languages of the website

The public pages have two parts. The **frame** is the same on every page: the header with its menus and
the status line, the menu of small screens, and the footer with the notice. Its words go through Gettext
and can be translated. The **page** inside the frame is written in English, as are the sign-in pages, the
dashboard and the administration pages.

No translation ships yet, so every reader sees English.

## Which language a reader gets

`BezgelorPortalWeb.Plugs.SiteLanguage` chooses it for each request, out of the languages that have a folder
below `apps/bezgelor_portal/priv/gettext`:

1. the one named in the address (`?lang=fr`), for that page only;
2. the browser's preferred one (`Accept-Language`); a region reads its language, so `fr-CA` gets `fr`;
3. English.

The choice is not stored. The frame names its language to screen readers (`lang="fr"` on the header, the
menu and the footer) while the page around it stays `lang="en"`.

## Adding or correcting a language

Run these in `apps/bezgelor_portal`.

1. `mix gettext.merge priv/gettext --locale fr --no-fuzzy` makes `priv/gettext/fr/LC_MESSAGES/default.po`, or
   brings it up to date. Use a two-letter code. This also makes an `errors.po`, for the messages of forms; it can
   stay empty.
2. Write the translation of each `msgid` in its `msgstr`. Leave a `msgstr` empty when unsure: that text shows
   in English.
3. `mix test test/bezgelor_portal_web/site_language_test.exs` names every text with a changed or missing
   placeholder, every text the site does not have, and every guess of the merge (`fuzzy`) nobody has read.
4. Open a few pages with `?lang=fr` at the end of the address, on a wide and on a narrow window. A longer
   word can push the header's links onto a second line.

A translation is written or read by someone who speaks the language well. The reviewer of a change that adds
one is a second such person.

## What stays as it is

| Text | Rule |
|---|---|
| `%{version}`, `%{command}` and every other `%{...}` | Keep it, spelled the same. It may move inside the sentence. |
| Chat commands (`/c bug`) | Never translated: the server knows only the English word. They reach the text as `%{command}`. |
| Bezgelor, WildStar, NCSOFT, Carbine Studios, Discord, GitHub, AGPL-3.0 | Names. |
| Names from the game (places, classes, creatures, items) | The client's own word in that language, from its language files, never a new one. Where the client has none, the English name. |
| The unofficial-project notice at the foot of the page | It is a legal statement. Leave it empty until the maintainers have approved the wording in that language. |

`%{day} %{month} %{year}` is the order of a date; change the order and the signs between them as the language
does ("1. Dezember 2026" is `%{day}. %{month} %{year}`). `player` and `players` follow a number that is shown
before them, so they are the word alone.

Address the reader as the game's client does in that language, and keep the sentences as short and plain as the
English.

## Changing the site's words

A new or changed text of the frame is written `gettext("...")` in the template. A label that is data, such as
a page's entry in the Community menu (`CommunityDocs.Pages`), is marked with `gettext_noop("...")` where it is
written and translated where it is shown. Then run `mix gettext.extract`, which writes
`priv/gettext/default.pot`, and commit that file with the change. `site_language_test.exs` fails when a word of
the frame is not marked or the file is out of date.

A sentence is one text, with placeholders for what changes in it. Do not build one out of pieces: other
languages order them differently.
