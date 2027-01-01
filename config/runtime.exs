import Config

# A variable the production release cannot run without: unset and empty both count as missing (an
# empty RESEND_API_KEY would otherwise start a server whose mail silently fails).
required_env = fn name, message ->
  case String.trim(System.get_env(name, "")) do
    "" -> raise message
    value -> value
  end
end

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/bezgelor_portal start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :bezgelor_portal, BezgelorPortalWeb.Endpoint, server: true
end

config :bezgelor_portal, BezgelorPortalWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

# DISCORD_INVITE_URL: the community's Discord invite (for example https://discord.gg/xxxx). Invites
# expire, so it is set just before release and when it changes. Unset or empty: the website shows no
# Discord links and points to GitHub issues and the in-game /c bug command instead.
# See BezgelorPortalWeb.Community.
case System.get_env("DISCORD_INVITE_URL") do
  url when url in [nil, ""] -> :ok
  url -> config :bezgelor_portal, :discord_invite_url, url
end

# DISCORD_CLIENT_ID, DISCORD_CLIENT_SECRET: Discord account linking on the settings page
# (BezgelorPortal.Discord, docs/design/discord-link.md). The id and the OAuth2 client secret of the
# community bot's existing Discord application; the portal never gets the bot token. The
# application lists https://<PHX_HOST>/settings/discord/callback under OAuth2 Redirects. Both unset:
# no Discord section on the settings page and the link routes are 404. One without the other stops
# the server at start, so a half-done setup is seen at once.
case config_env() != :test &&
       {String.trim(System.get_env("DISCORD_CLIENT_ID", "")),
        String.trim(System.get_env("DISCORD_CLIENT_SECRET", ""))} do
  {"", ""} ->
    :ok

  {id, secret} when id != "" and secret != "" ->
    config :bezgelor_portal, :discord_oauth, client_id: id, client_secret: secret

  {_, _} ->
    raise "DISCORD_CLIENT_ID and DISCORD_CLIENT_SECRET are set together or not at all"

  false ->
    :ok
end

# OIDC_*: signing in to one other site with a Bezgelor account (BezgelorPortal.Oidc,
# docs/design/openid-provider.md says how to make the values). The issuer is this website's address
# without a final slash, the redirect address is the other site's, the secret is stored as its
# SHA-256, and the key is an RSA private key (PEM, in Base64 on one line). All unset: the endpoints
# are 404. Some without the others stop the server at start. Nothing here prints a value.
oidc =
  for {name, key} <- [
        {"OIDC_ISSUER", :issuer},
        {"OIDC_CLIENT_ID", :client_id},
        {"OIDC_CLIENT_NAME", :client_name},
        {"OIDC_REDIRECT_URI", :redirect_uri},
        {"OIDC_CLIENT_SECRET_SHA256", :client_secret_sha256},
        {"OIDC_SIGNING_KEY", :signing_key}
      ],
      config_env() != :test,
      value = String.trim(System.get_env(name, "")),
      value != "",
      do: {key, value}

case length(oidc) do
  0 ->
    :ok

  6 ->
    if String.ends_with?(oidc[:issuer], "/"), do: raise("OIDC_ISSUER ends with a slash")
    config :bezgelor_portal, :oidc_provider, oidc

  _ ->
    raise "OIDC_ISSUER, OIDC_CLIENT_ID, OIDC_CLIENT_NAME, OIDC_REDIRECT_URI, " <>
            "OIDC_CLIENT_SECRET_SHA256 and OIDC_SIGNING_KEY are set together or not at all"
end

# RATE_LIMIT_MODE (reject, log or off): what the per-connection message-rate limits do
# (BezgelorProtocol.RateLimit; the limits are in BezgelorProtocol.TrustChecks). Production rejects
# unless it is set: a message over its family's limit is dropped and a sustained flood disconnects.
# Development keeps config/dev.exs's log unless it is set; tests are never changed (config/test.exs).
# The movement check keeps its own mode.
case config_env() != :test && String.downcase(String.trim(System.get_env("RATE_LIMIT_MODE", ""))) do
  false ->
    :ok

  "" ->
    if config_env() == :prod, do: config(:bezgelor_protocol, :trust_checks, rate_limit: [mode: :reject])

  value when value in ["reject", "log", "off"] ->
    mode = %{"reject" => :reject, "log" => :log, "off" => :off}[value]
    config :bezgelor_protocol, :trust_checks, rate_limit: [mode: mode]

  value ->
    raise "RATE_LIMIT_MODE is not reject, log or off: #{inspect(value)}"
end

# SESSION_MAX_AGE_DAYS: how long a website session lasts after its sign-in (BezgelorPortal.Auth,
# session_max_age_seconds/0). Unset keeps 30 days.
case config_env() != :test && String.trim(System.get_env("SESSION_MAX_AGE_DAYS", "")) do
  value when value in [false, ""] ->
    :ok

  value ->
    case Integer.parse(value) do
      {days, ""} when days >= 1 and days <= 365 ->
        config :bezgelor_portal, session_max_age_seconds: days * 86_400

      _ ->
        raise "SESSION_MAX_AGE_DAYS is not a number of days from 1 to 365: #{inspect(value)}"
    end
end

# SESSION_COOKIE_SECURE: whether the website's session cookie is marked Secure. Unset: when the
# request came over HTTPS (BezgelorPortalWeb.Endpoint.secure_cookie?/1); true: always; false: never.
case config_env() != :test && String.downcase(String.trim(System.get_env("SESSION_COOKIE_SECURE", ""))) do
  value when value in [false, ""] -> :ok
  value when value in ["true", "1", "on", "yes"] -> config :bezgelor_portal, session_cookie_secure: true
  value when value in ["false", "0", "off", "no"] -> config :bezgelor_portal, session_cookie_secure: false
  value -> raise "SESSION_COOKIE_SECURE is not true or false: #{inspect(value)}"
end

# GRAFANA_PATH: where Grafana is served on this website (docs/observability.md, "Grafana in the
# admin area"), usually /admin/grafana/. Set, the admin sidebar links to it for accounts with
# server.view_metrics. Unset: no link.
case config_env() != :test && String.trim(System.get_env("GRAFANA_PATH", "")) do
  value when value in [false, ""] ->
    :ok

  "//" <> _ = value ->
    raise "GRAFANA_PATH is not a path on this website (it starts with one /): #{inspect(value)}"

  "/" <> _ = path ->
    config :bezgelor_portal, grafana_path: path

  value ->
    raise "GRAFANA_PATH is not a path on this website (it starts with one /): #{inspect(value)}"
end

# ACTIVITY_EXPORT_MAX_ROWS and ACTIVITY_EXPORT_PER_HOUR: a player's own activity download
# (/activity/export) holds at most this many events (and as many combat rollups; 1 to 100000) and
# may be asked for this many times an hour per account (1 to 100). Unset: 100000 and 3
# (BezgelorPortalWeb.EventStreamExportController.player_limits/0).
activity_export =
  for {name, key, max} <- [{"ACTIVITY_EXPORT_MAX_ROWS", :max_rows, 100_000}, {"ACTIVITY_EXPORT_PER_HOUR", :per_hour, 100}],
      value <- [config_env() != :test && String.trim(System.get_env(name, ""))],
      value not in [false, ""] do
    case Integer.parse(value) do
      {n, ""} when n >= 1 and n <= max -> {key, n}
      _ -> raise "#{name} is not a whole number from 1 to #{max}: #{inspect(value)}"
    end
  end

if activity_export != [], do: config(:bezgelor_portal, :activity_export, activity_export)

# LOG_FORMAT=json: one JSON object per log line with every metadata key
# (BezgelorCore.LogFormatter.JSON), for log shipping. Unset: the readable console
# format. LOG_LEVEL (debug, info, warning, error) sets the primary level in
# production (config/prod.exs defaults to info).
if System.get_env("LOG_FORMAT") == "json" do
  config :logger, :default_formatter,
    format: {BezgelorCore.LogFormatter.JSON, :format},
    metadata: :all
end

# The in-game store's economy mode: STOREFRONT_MODE=free shows every price as 0 and grants
# purchases; unset or "paid" (the default) charges, with the premium currencies by GM grant
# (docs/research/2026-10-12-storefront.md).
case System.get_env("STOREFRONT_MODE") do
  "free" -> config :bezgelor_world, storefront_mode: :free
  "paid" -> config :bezgelor_world, storefront_mode: :paid
  _ -> :ok
end

# Days the client keeps the store's offers after a catalog (the client erases an offer whose end time
# has passed; BezgelorProtocol.Packets.World.ServerStoreOffers). Default 14, at most 24 (a longer one
# overflows the client's timer). 0 sends an end time of 0, which empties the store: only to reproduce that.
case System.get_env("STOREFRONT_OFFER_LIFETIME_DAYS") do
  nil -> :ok
  days -> config :bezgelor_world, storefront_offer_lifetime_days: String.to_integer(days)
end

# CHAT_LOG_RETENTION_DAYS: how many days chat moderation log lines are kept (0 keeps none). The
# default is in config/config.exs, which a release evaluates when it is built, so the value from the
# server's environment is read here, when the release starts.
case String.trim(System.get_env("CHAT_LOG_RETENTION_DAYS", "")) do
  "" ->
    :ok

  days ->
    case Integer.parse(days) do
      {n, ""} when n >= 0 ->
        config :bezgelor_world, chat_log_retention_days: n

      _ ->
        raise "CHAT_LOG_RETENTION_DAYS is not a whole number of days: #{inspect(days)}"
    end
end

# CREATURE_TURN: how a creature's client turns it to the player it fights
# (BezgelorWorld.Zone.CreatureTurn): snap (at once, the default) or sweep (through the headings
# between, over half a second). Unset keeps config/config.exs's value; `/c creature turn sweep|snap`
# switches a running server.
case config_env() != :test && String.downcase(String.trim(System.get_env("CREATURE_TURN", ""))) do
  value when value in [false, ""] -> :ok
  "sweep" -> config :bezgelor_world, creature_face_blend: true
  "snap" -> config :bezgelor_world, creature_face_blend: false
  value -> raise "CREATURE_TURN is not sweep or snap: #{inspect(value)}"
end

# FALL_DAMAGE: off, log or on (the default) (BezgelorWorld.Zone.FallDamage).
case config_env() != :test && String.downcase(String.trim(System.get_env("FALL_DAMAGE", ""))) do
  value when value in [false, ""] -> :ok
  value when value in ~w(off log on) -> config :bezgelor_world, fall_damage: String.to_atom(value)
  value -> raise "FALL_DAMAGE is not off, log or on: #{inspect(value)}"
end

# STACK_PROPERTY_MODIFIERS: trailblazing, all or off: which auras' stacks multiply their property modifiers
# (BezgelorWorld.Spell.PropertyModifiers). Unset keeps config.exs (trailblazing).
case config_env() != :test && String.downcase(String.trim(System.get_env("STACK_PROPERTY_MODIFIERS", ""))) do
  value when value in [false, ""] -> :ok
  "trailblazing" -> config :bezgelor_world, stack_property_modifiers: :trailblazing
  "all" -> config :bezgelor_world, stack_property_modifiers: :all
  value when value in ~w(0 false off no) -> config :bezgelor_world, stack_property_modifiers: :off
  value -> raise "STACK_PROPERTY_MODIFIERS is not trailblazing, all or off: #{inspect(value)}"
end

# FRAGMENT_ZERO_EXIT: false leaves the exit ship of Fragment Zero out (BezgelorWorld.Scripts.Shiphand.exit_ship/1). Unset
# keeps config.exs (on).
case config_env() != :test && String.downcase(String.trim(System.get_env("FRAGMENT_ZERO_EXIT", ""))) do
  value when value in [false, ""] -> :ok
  value when value in ~w(1 true on yes) -> config :bezgelor_world, fragment_zero_exit: true
  value when value in ~w(0 false off no) -> config :bezgelor_world, fragment_zero_exit: false
  value -> raise "FRAGMENT_ZERO_EXIT is not true or false: #{inspect(value)}"
end

# CREATURE_INDEX (on or off) and CREATURE_INDEX_CHECK_EVERY (one query in n checked, 0 off): the
# creature index (BezgelorWorld.Zone.CreatureIndex). config.exs reads them when the release is built;
# these read them when the server starts. Unset keeps the built value.
case config_env() != :test && String.downcase(String.trim(System.get_env("CREATURE_INDEX", ""))) do
  value when value in [false, ""] ->
    :ok

  value when value in ["on", "off"] ->
    config :bezgelor_world, creature_index: [use: value == "on"]

  value ->
    raise "CREATURE_INDEX is not on or off: #{inspect(value)}"
end

case config_env() != :test && String.trim(System.get_env("CREATURE_INDEX_CHECK_EVERY", "")) do
  value when value in [false, ""] ->
    :ok

  value ->
    case Integer.parse(value) do
      {n, ""} when n >= 0 -> config :bezgelor_world, creature_index: [check_every: n]
      _ -> raise "CREATURE_INDEX_CHECK_EVERY is not a whole number: #{inspect(value)}"
    end
end

# ZONE_SLOW_TICK_MS: a zone tick that takes this many milliseconds or longer is logged with the time of each of
# its parts (`[ZoneSlow] zone W/I: tick took ...`, BezgelorWorld.Zone.TickPhases); off turns it off. Unset keeps
# the default, 40. A running server can change it with
# `Application.put_env(:bezgelor_world, :zone_slow_tick_ms, ms)`; every zone reads it again within a second.
case config_env() != :test &&
       String.downcase(String.trim(System.get_env("ZONE_SLOW_TICK_MS", ""))) do
  value when value in [false, ""] ->
    :ok

  "off" ->
    config :bezgelor_world, zone_slow_tick_ms: nil

  value ->
    case Integer.parse(value) do
      {n, ""} when n >= 0 ->
        config :bezgelor_world, zone_slow_tick_ms: n

      _ ->
        raise "ZONE_SLOW_TICK_MS is not a whole number of milliseconds or off: #{inspect(value)}"
    end
end

# ZONE_SLOW_TICK_LOG_EVERY_MS: a zone writes at most one slow-tick line (ZONE_SLOW_TICK_MS) this often; the next
# line counts the slow ticks in between ("+N more slow ticks since the last line"), and the
# [:bezgelor, :zone, :slow_tick] event is still sent for each; a stretch that ends before its next line has its count
# logged once that long passes with no slow tick. 0 or off logs every slow tick. Unset keeps the
# default, 10000. A running server can change it with
# `Application.put_env(:bezgelor_world, :zone_slow_tick_log_every_ms, ms)`; every zone reads it again within a second.
case config_env() != :test &&
       String.downcase(String.trim(System.get_env("ZONE_SLOW_TICK_LOG_EVERY_MS", ""))) do
  value when value in [false, ""] ->
    :ok

  "off" ->
    config :bezgelor_world, zone_slow_tick_log_every_ms: nil

  value ->
    case Integer.parse(value) do
      {n, ""} when n >= 0 ->
        config :bezgelor_world, zone_slow_tick_log_every_ms: n

      _ ->
        raise "ZONE_SLOW_TICK_LOG_EVERY_MS is not a whole number of milliseconds or off: #{inspect(value)}"
    end
end

# ZONE_MAP_RETRY_MS: how long a map with no zone file (BezgelorData.ZoneMap) waits before its file is looked for
# again. A map's file is read once and kept in memory; this only decides when a file that appears later is seen.
# Read when the server starts. Unset keeps 30000.
case config_env() != :test && String.trim(System.get_env("ZONE_MAP_RETRY_MS", "")) do
  value when value in [false, ""] ->
    :ok

  value ->
    case Integer.parse(value) do
      {n, ""} when n >= 0 -> config :bezgelor_data, zone_map_retry_ms: n
      _ -> raise "ZONE_MAP_RETRY_MS is not a whole number of milliseconds: #{inspect(value)}"
    end
end

# PLAYER_VIEW_RANGE (metres) and PLAYER_FORGET_RANGE (metres): how far players see each other (BezgelorWorld.Zone.PlayerViews).
# Unset keeps config.exs's 200 (the creature view's). A range creates a player for another within it, destroys it beyond
# the forget range (the view range plus 20 unless set) and sends what is about a player to those who have it. 0 is the
# whole zone, as 1.2.0 did: every player is created for every other and sent every relay. Read when the server starts.
parse_metres = fn name ->
  case String.trim(System.get_env(name, "")) do
    "" ->
      nil

    value ->
      case Float.parse(value) do
        {n, ""} when n >= 0 -> n
        _ -> raise "#{name} is not a number of metres: #{inspect(value)}"
      end
  end
end

player_view =
  if config_env() != :test,
    do: Enum.reject([range: parse_metres.("PLAYER_VIEW_RANGE"), forget: parse_metres.("PLAYER_FORGET_RANGE")], &(elem(&1, 1) == nil)),
    else: []

if player_view != [], do: config(:bezgelor_world, player_view: player_view)

# LOGOUT_COUNTDOWN_SECONDS: how long a logout outside a capital or a residence waits. Unset keeps
# the game's 30 seconds; 0 lets a testing server switch characters at once.
case config_env() != :test && String.trim(System.get_env("LOGOUT_COUNTDOWN_SECONDS", "")) do
  value when value in [false, ""] ->
    :ok

  value ->
    case Integer.parse(value) do
      {seconds, ""} when seconds >= 0 and seconds <= 600 ->
        config :bezgelor_protocol, logout_countdown_ms: seconds * 1_000

      _ ->
        raise "LOGOUT_COUNTDOWN_SECONDS is not a number of seconds from 0 to 600: #{inspect(value)}"
    end
end

# Connection limits (BezgelorProtocol.ConnectionLimits; each value and its basis is in
# docs/design/designed-values.md, "Network and session"). Each variable is a positive whole
# number; unset keeps the default. Tests use the defaults whatever the shell has set.
#   GAME_MAX_CONNECTIONS         connections the realm and the world listener each accept (4096)
#   GAME_MAX_CONNECTIONS_PER_IP  realm or world connections one address may hold at once (32)
#   GAME_AUTH_TIMEOUT_SECONDS    time a realm or world connection has to authenticate (15)
#   GAME_IDLE_TIMEOUT_SECONDS    silence after which a realm or world connection closes (180)
#   GAME_INACTIVITY_WARNING_SECONDS  time without input after which a player is told of the logout (1500)
#   GAME_INACTIVITY_LOGOUT_SECONDS   time without input after which a player is logged out (1800)
#   GAME_SEND_TIMEOUT_SECONDS    longest a send to a realm or world client that reads nothing waits (30)
#   STS_MAX_CONNECTIONS          connections the login listener accepts (4096)
#   STS_MAX_CONNECTIONS_PER_IP   login connections one address may hold at once (32)
#   STS_IDLE_TIMEOUT_SECONDS     silence after which a login connection closes (90)
#   GAME_MAX_FRAME_BYTES         largest frame a realm or world connection accepts (131076)
#   GAME_MAX_BUFFER_BYTES        data a realm or world connection holds for incomplete frames (1048576)
#   GAME_CONNECTION_MAX_HEAP_MB  heap ceiling of a realm or world connection process (1024)
#   STS_MAX_HEADER_BYTES         header section of one login request (8192)
#   STS_MAX_BODY_BYTES           body of one login request (16384)
#   STS_CONNECTION_MAX_HEAP_MB   heap ceiling of a login connection process (64)
connection_limits =
  for {name, scope, key, scale} <- [
        {"GAME_MAX_CONNECTIONS", :game, :max_connections, 1},
        {"GAME_MAX_CONNECTIONS_PER_IP", :game, :max_per_ip, 1},
        {"GAME_AUTH_TIMEOUT_SECONDS", :game, :auth_deadline_ms, 1_000},
        {"GAME_IDLE_TIMEOUT_SECONDS", :game, :idle_timeout_ms, 1_000},
        {"GAME_INACTIVITY_WARNING_SECONDS", :game, :inactivity_warning_ms, 1_000},
        {"GAME_INACTIVITY_LOGOUT_SECONDS", :game, :inactivity_logout_ms, 1_000},
        {"GAME_SEND_TIMEOUT_SECONDS", :game, :send_timeout_ms, 1_000},
        {"STS_MAX_CONNECTIONS", :sts, :max_connections, 1},
        {"STS_MAX_CONNECTIONS_PER_IP", :sts, :max_per_ip, 1},
        {"STS_IDLE_TIMEOUT_SECONDS", :sts, :idle_timeout_ms, 1_000},
        {"GAME_MAX_FRAME_BYTES", :game, :max_frame_bytes, 1},
        {"GAME_MAX_BUFFER_BYTES", :game, :max_buffer_bytes, 1},
        {"GAME_CONNECTION_MAX_HEAP_MB", :game, :max_heap_bytes, 1_048_576},
        {"STS_MAX_HEADER_BYTES", :sts, :max_header_bytes, 1},
        {"STS_MAX_BODY_BYTES", :sts, :max_body_bytes, 1},
        {"STS_CONNECTION_MAX_HEAP_MB", :sts, :max_heap_bytes, 1_048_576}
      ],
      value = String.trim(System.get_env(name, "")),
      config_env() != :test and value != "",
      reduce: [] do
    acc ->
      case Integer.parse(value) do
        {n, ""} when n > 0 ->
          Keyword.update(acc, scope, [{key, n * scale}], &Keyword.put(&1, key, n * scale))

        _ ->
          raise "#{name} is not a positive whole number: #{inspect(value)}"
      end
  end

# A player is told of the logout before it comes (the values unset: `BezgelorProtocol.ConnectionLimits`).
warning = get_in(connection_limits, [:game, :inactivity_warning_ms]) || 1_500_000
logout = get_in(connection_limits, [:game, :inactivity_logout_ms]) || 1_800_000

if warning >= logout do
  raise "GAME_INACTIVITY_LOGOUT_SECONDS (1800 unless set) is not more than GAME_INACTIVITY_WARNING_SECONDS (1500 unless set)"
end

if connection_limits != [], do: config(:bezgelor_protocol, :connection_limits, connection_limits)

# CREATURE_DAMAGE_MULTIPLIER: how much harder creatures hit players (1.0 = unchanged, 2 = double;
# BezgelorWorld.Spell.DamageCalculator.creature_scaled/3). Unset keeps config/config.exs's value.
# Tests always use the data's own damage (config/test.exs), whatever the shell has set.
case config_env() != :test && String.trim(System.get_env("CREATURE_DAMAGE_MULTIPLIER", "")) do
  value when value in [false, ""] ->
    :ok

  value ->
    case Float.parse(value) do
      {x, ""} when x >= 0 ->
        config :bezgelor_world, creature_damage_multiplier: x

      _ ->
        raise "CREATURE_DAMAGE_MULTIPLIER is not a number: #{inspect(value)}"
    end
end

# GATHERING_TOOL_DAMAGE_MULTIPLIER: how much faster than the client's own figures a gathering
# tool breaks its nodes (1.0 = as the client has it; BezgelorWorld.Harvest.Tools). The yield does
# not change. Unset keeps config/config.exs's value.
case config_env() != :test && String.trim(System.get_env("GATHERING_TOOL_DAMAGE_MULTIPLIER", "")) do
  value when value in [false, ""] ->
    :ok

  value ->
    case Float.parse(value) do
      {x, ""} when x >= 0 ->
        config :bezgelor_world, gathering_tool_damage_multiplier: x

      _ ->
        raise "GATHERING_TOOL_DAMAGE_MULTIPLIER is not a number: #{inspect(value)}"
    end
end

# Live events (holidays) that are on (docs/design/live-events.md): LIVE_EVENTS, comma separated ids
# of apps/bezgelor_data/priv/data/designed_live_events.json (`winterfest`). Unset, none. These are on
# whatever the calendar says. LIVE_EVENT_CALENDAR is a calendar file of your own, or `off`; unset, the
# shipped dates (designed_event_calendar.json).
if live_events = System.get_env("LIVE_EVENTS") do
  config :bezgelor_world,
    live_events: live_events |> String.split(",", trim: true) |> Enum.map(&String.trim/1)
end

if calendar = System.get_env("LIVE_EVENT_CALENDAR") do
  config :bezgelor_world, live_event_calendar: if(calendar == "off", do: false, else: calendar)
end

# The server instance this node runs (docs/design/instances.md). INSTANCE_NAME labels it
# (production, testing) in the realm list, the admin portal, bug reports and their mail; a release
# without it is production. INSTANCE_DEFAULT_ROLES names the roles every account holds on this
# instance without an assignment, comma separated (BezgelorCore.Realm.default_roles/0); unset, the
# testing instance gives everyone Tester and every other instance gives nothing. REALM_ID (below,
# and in config/config.exs) is the instance's row in the realm list.
instance_name =
  case System.get_env("INSTANCE_NAME", "") |> String.trim() |> String.downcase() do
    "" -> if config_env() == :prod, do: "production"
    name -> name
  end

# INSTANCE_DISPOSABLE=1 marks a disposable test world (Arboria, INSTANCE_NAME=arboria;
# docs/design/test-world.md): wiped at will, every account a Tester there unless
# INSTANCE_DEFAULT_ROLES says otherwise, and refused at boot when it looks like live or its database
# is not marked disposable (BezgelorWorld.TestWorldGuard).
instance_disposable =
  String.downcase(String.trim(System.get_env("INSTANCE_DISPOSABLE", ""))) in ~w(1 true on yes)

instance_roles =
  System.get_env("INSTANCE_DEFAULT_ROLES") ||
    if(instance_name == "testing" or instance_disposable, do: "Tester")

# A disposable test world gives an arriving account ready-made characters
# (BezgelorProtocol.StarterCharacters); INSTANCE_STARTER_CHARACTERS=off stops that.
instance_starter_characters =
  String.downcase(String.trim(System.get_env("INSTANCE_STARTER_CHARACTERS", ""))) not in ~w(0 false off no)

if instance_name || instance_roles || instance_disposable do
  config :bezgelor_world, :instance,
    name: instance_name,
    default_roles: instance_roles || "",
    disposable: instance_disposable,
    starter_characters: instance_starter_characters

  # A new tester's ready-made characters are twelve creations at once.
  if instance_disposable, do: config(:bezgelor_world, :abuse, character_churn: {30, 60})
end

# Player bots (BezgelorBots; docs/design/bot-link.md). BOTS=on lets bot programs sign in to Bot Link on
# 127.0.0.1:BOTS_PORT (default 4510). BOTS_EXTERNAL=on says that a TLS proxy on this host passes
# programs from other machines on to it. BOTS_MAX is how many bots may be in the world at once
# (default 600), BOTS_PER_PERSON how many of one person's (default 5), BOTS_TOKEN_DAYS how long a
# program's token works (default 30). Unset: no bots.
if config_env() != :test and String.downcase(String.trim(System.get_env("BOTS", ""))) in ~w(on true 1) do
  number = fn name, range ->
    case String.trim(System.get_env(name, "")) do
      "" ->
        nil

      value ->
        case Integer.parse(value) do
          {n, ""} -> if n in range, do: n, else: raise("#{name} is not from #{range.first} to #{range.last}: #{n}")
          _ -> raise "#{name} is not a whole number: #{inspect(value)}"
        end
    end
  end

  external? = String.downcase(String.trim(System.get_env("BOTS_EXTERNAL", ""))) in ~w(on true 1)

  config :bezgelor_bots,
    enabled: true,
    link: %{port: number.("BOTS_PORT", 1..65_535) || 4510, external: external?},
    limits:
      for(
        {key, n} <- [total: number.("BOTS_MAX", 0..10_000), per_owner: number.("BOTS_PER_PERSON", 0..10_000)],
        n != nil,
        into: %{},
        do: {key, n}
      )

  if days = number.("BOTS_TOKEN_DAYS", 1..365), do: config(:bezgelor_db, bot_token_days: days)
end

# Saving player progress (BezgelorDb.WriteBehind; docs/architecture.md, "Saving Player Progress").
# WRITE_BEHIND=off writes loot, experience and quest progress before the player is told (nothing
# is queued, but a slow disk slows the game); WRITE_BEHIND_ASYNC_COMMIT=off makes those writes wait
# for the disk (a crash of Postgres or the host then loses none of them; a little slower). Unset:
# both on. The trades, mail and other synchronous writes always wait for the disk.
write_behind =
  for {name, key} <- [{"WRITE_BEHIND", :enabled}, {"WRITE_BEHIND_ASYNC_COMMIT", :async_commit}],
      value = System.get_env(name, "") |> String.trim() |> String.downcase(),
      value in ~w(on off true false 1 0),
      do: {key, value in ~w(on true 1)}

if write_behind != [] do
  config :bezgelor_db, :write_behind, write_behind
end

# Password guessing (BezgelorAuth.LoginThrottle, the game login and the website): how many refused
# passwords in a row lock an account (LOGIN_FAILURES_PER_ACCOUNT, default 5) or a client address or
# IPv6 /64 (LOGIN_FAILURES_PER_ADDRESS, default 20) out (1 minute, doubling with each further
# one), the longest an account's lockout gets (LOGIN_LOCKOUT_MAX_MINUTES, default 15), and how
# many refused proofs one game login connection may have before it is closed
# (LOGIN_FAILURES_PER_CONNECTION, default 3). Unset keeps the defaults; tests keep them always.
login_throttle =
  for {name, key, scale} <- [
        {"LOGIN_FAILURES_PER_ACCOUNT", :account_free, 1},
        {"LOGIN_FAILURES_PER_ADDRESS", :ip_free, 1},
        {"LOGIN_LOCKOUT_MAX_MINUTES", :account_max_ms, 60_000},
        {"LOGIN_FAILURES_PER_CONNECTION", :connection_failures, 1}
      ],
      config_env() != :test,
      value = String.trim(System.get_env(name, "")),
      value != "" do
    case Integer.parse(value) do
      {n, ""} when n >= 1 and n <= 10_000 -> {key, n * scale}
      _ -> raise "#{name} is not a whole number from 1 to 10000: #{inspect(value)}"
    end
  end

if login_throttle != [] do
  config :bezgelor_auth, :login_throttle, login_throttle
end

# SIGNUP_LIMIT_PER_HOUR: the website's cap on new accounts per hour from all addresses together
# (BezgelorPortal.RateLimiter.check_registration_global/0). Unset: 120.
case config_env() != :test && String.trim(System.get_env("SIGNUP_LIMIT_PER_HOUR", "")) do
  value when value in [false, ""] ->
    :ok

  value ->
    case Integer.parse(value) do
      {n, ""} when n >= 1 and n <= 100_000 ->
        config :bezgelor_portal, :rate_limits, signup_global: {n, 60 * 60_000}

      _ ->
        raise "SIGNUP_LIMIT_PER_HOUR is not a whole number from 1 to 100000: #{inspect(value)}"
    end
end

# The event stream's IP hash salt (docs/research/2026-10-11-event-stream.md). Unset: a
# random salt generated once and kept in the event_settings table.
if salt = System.get_env("EVENTS_IP_SALT") do
  config :bezgelor_events, ip_salt: salt
end

# The realm handoff (docs/design/test-world.md): one login for live and a disposable test world.
# Off unless REALM_HANDOFF_SECRET is set (never in tests, which configure it themselves).
#   live:       REALM_HANDOFF_SECRET, HANDOFF_REALMS (trusted test realm ids, comma separated) and
#               HANDOFF_LISTEN (the private listener, default 127.0.0.1:4003)
#   test world: REALM_HANDOFF_SECRET (the same) and HANDOFF_URL (live's listener, http://host:port)
handoff_secret = System.get_env("REALM_HANDOFF_SECRET", "") |> String.trim()

if config_env() != :test and handoff_secret != "" do
  if byte_size(handoff_secret) < 32,
    do: raise("REALM_HANDOFF_SECRET must be at least 32 characters (openssl rand -hex 32)")

  realms =
    System.get_env("HANDOFF_REALMS", "")
    |> String.split(",", trim: true)
    |> Enum.map(fn id ->
      case Integer.parse(String.trim(id)) do
        {n, ""} when n > 0 -> n
        _ -> raise "HANDOFF_REALMS holds realm ids separated by commas: #{inspect(id)}"
      end
    end)

  listen =
    with [ip, port] <-
           System.get_env("HANDOFF_LISTEN", "127.0.0.1:4003")
           |> String.trim()
           |> String.split(":"),
         {:ok, ip} <- :inet.parse_address(String.to_charlist(ip)),
         {port, ""} when port in 1..65_535 <- Integer.parse(port) do
      {ip, port}
    else
      _ -> raise "HANDOFF_LISTEN is ADDRESS:PORT (for example 127.0.0.1:4003)"
    end

  url =
    case System.get_env("HANDOFF_URL", "") |> String.trim() do
      "" ->
        nil

      url ->
        case URI.parse(url) do
          %URI{scheme: scheme, host: host, path: path}
          when scheme in ["http", "https"] and is_binary(host) and path in [nil, "", "/"] ->
            String.trim_trailing(url, "/")

          _ ->
            raise "HANDOFF_URL is http://host:port with no path: #{inspect(url)}"
        end
    end

  # Live's return tickets are signed with a key the test world never sees, derived from this
  # node's SECRET_KEY_BASE (a random key per start when it is unset, as in development).
  ticket_key =
    case System.get_env("SECRET_KEY_BASE", "") do
      "" -> nil
      base -> :crypto.mac(:hmac, :sha256, base, "bezgelor realm handoff return ticket v1")
    end

  config :bezgelor_protocol, :handoff,
    secret: handoff_secret,
    realms: realms,
    listen: listen,
    url: url,
    ticket_key: ticket_key
end

# The feed of runs (docs/design/run-feed.md): a feed of dungeon, expedition and world boss runs that clients read. Off unless
# RUN_FEED_KEY and RUN_FEED_DATABASE_URL are set, together or not at all (never in tests, which configure it themselves).
#   RUN_FEED_KEY            the feed's key: whoever has it can read every run
#   RUN_FEED_DATABASE_URL   the feed's own database, not the main one
#   RUN_FEED_LISTEN         where the feed listens, default 127.0.0.1:4005
#   RUN_FEED_START          nothing is recorded before this moment (2027-01-20T18:00:00Z)
#   RUN_FEED_WORLD_BOSSES   0 or false leaves world bosses out
#   RUN_FEED_VIEWER         where "My runs" links to, an https address with {kind} (player, guild, run) and {id} in it; unset: no links
if config_env() != :test do
  setting = fn name -> System.get_env(name, "") |> String.trim() end

  case {setting.("RUN_FEED_KEY"), setting.("RUN_FEED_DATABASE_URL")} do
    {"", ""} ->
      :ok

    {key, url} when key == "" or url == "" ->
      raise "RUN_FEED_KEY and RUN_FEED_DATABASE_URL are set together or not at all"

    {key, url} ->
      if byte_size(key) < 24, do: raise("RUN_FEED_KEY must be at least 24 characters")
      if url == System.get_env("DATABASE_URL"), do: raise("RUN_FEED_DATABASE_URL must not be the main database")

      listen =
        with [_, ip, port] <- Regex.run(~r/^\[?([^\]]+)\]?:(\d+)$/, System.get_env("RUN_FEED_LISTEN", "127.0.0.1:4005") |> String.trim()),
             {:ok, ip} <- :inet.parse_address(String.to_charlist(ip)),
             port when port in 1..65_535 <- String.to_integer(port) do
          {ip, port}
        else
          _ -> raise "RUN_FEED_LISTEN is ADDRESS:PORT (for example 127.0.0.1:4005)"
        end

      start_at =
        case setting.("RUN_FEED_START") do
          "" ->
            nil

          text ->
            case DateTime.from_iso8601(text) do
              {:ok, at, _} -> at
              _ -> raise "RUN_FEED_START is a moment like 2027-01-20T18:00:00Z"
            end
        end

      config :bezgelor_runs,
        key: key,
        viewer: if((viewer = setting.("RUN_FEED_VIEWER")) != "", do: viewer),
        listen: listen,
        start_at: start_at,
        world_bosses: setting.("RUN_FEED_WORLD_BOSSES") not in ["0", "false"]

      config :bezgelor_runs, Bezgelor.Runs.Repo, url: url
  end
end

if config_env() == :prod and System.get_env("LOG_LEVEL") in ~w(debug info notice warning error) do
  config :logger, level: String.to_existing_atom(System.get_env("LOG_LEVEL"))
end

if config_env() == :prod do
  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    required_env.("SECRET_KEY_BASE", """
    environment variable SECRET_KEY_BASE is missing.
    You can generate one by calling: mix phx.gen.secret
    """)

  # The game login answers an email without an account with a made-up salt and key derived from
  # this secret (BezgelorAuth.Sts.Session.start_decoy_login/2), so that its replies do not tell
  # which emails have accounts. LOGIN_DECOY_SECRET, or derived from SECRET_KEY_BASE: it must stay
  # the same across restarts (a changed salt for the same email would give it away).
  decoy_secret =
    case String.trim(System.get_env("LOGIN_DECOY_SECRET", "")) do
      "" -> :crypto.mac(:hmac, :sha256, secret_key_base, "bezgelor login decoy")
      secret -> secret
    end

  config :bezgelor_auth, decoy_secret: decoy_secret

  # PHX_HOST: the website's host name (links in mail, LiveView's origin check). There is no
  # default: a production server that answers for "example.com" is a misconfiguration to refuse.
  host =
    case String.trim(System.get_env("PHX_HOST", "")) do
      "" ->
        raise """
        environment variable PHX_HOST is missing: set it to the website's host name, for
        example bezgelor.com (deploy/env.example).
        """

      host ->
        host
    end

  config :bezgelor_portal, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :bezgelor_portal, BezgelorPortalWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # PHX_IP: the address the portal listens on. Unset: every interface (IPv6 and IPv4).
      # Behind a reverse proxy on the same host (deploy/), set PHX_IP=127.0.0.1.
      ip:
        case System.get_env("PHX_IP", "") do
          "" ->
            {0, 0, 0, 0, 0, 0, 0, 0}

          ip ->
            case :inet.parse_address(String.to_charlist(ip)) do
              {:ok, address} -> address
              {:error, _} -> raise "PHX_IP is not an IP address: #{inspect(ip)}"
            end
        end
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :bezgelor_portal, BezgelorPortalWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :bezgelor_portal, BezgelorPortalWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end

if config_env() == :prod do
  database_url =
    required_env.("DATABASE_URL", "DATABASE_URL environment variable is missing")

  config :bezgelor_db, BezgelorDb.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10")

  # TOTP secrets (portal and game 2-Step Verification) are encrypted with
  # CLOAK_KEY: refuse to start with the public dev key or a malformed key.
  cloak_key =
    with b64 when is_binary(b64) <- System.get_env("CLOAK_KEY"),
         {:ok, key} when byte_size(key) == 32 <- Base.decode64(b64) do
      key
    else
      _ ->
        raise """
        environment variable CLOAK_KEY is missing or not base64 of 32 bytes.
        Generate one with: :crypto.strong_rand_bytes(32) |> Base.encode64()
        """
    end

  config :bezgelor_db, BezgelorDb.Vault,
    ciphers: [default: {Cloak.Ciphers.AES.GCM, tag: "AES.GCM.V1", key: cloak_key}]
end

# The Prometheus endpoint (GET /metrics on 127.0.0.1): off unless METRICS_PORT is set.
case config_env() != :test && String.trim(System.get_env("METRICS_PORT", "")) do
  value when value in [false, ""] ->
    :ok

  value ->
    case Integer.parse(value) do
      {n, ""} when n in 1..65_535 -> config :bezgelor_portal, :metrics_port, n
      _ -> raise "METRICS_PORT is not a port number: #{inspect(value)}"
    end
end

if config_env() == :prod do
  # The game servers and the health API. config/config.exs reads the same variables, but in a
  # release config.exs is evaluated when the release is built, so the values that differ per
  # server are read again here, when the release starts. deploy/env.example lists them all.
  port = fn name, default ->
    case System.get_env(name, "") do
      "" ->
        default

      value ->
        case Integer.parse(value) do
          {n, ""} when n in 1..65_535 -> n
          _ -> raise "#{name} is not a port number: #{inspect(value)}"
        end
    end
  end

  ip = fn name, default ->
    value = System.get_env(name, "")
    value = if value == "", do: default, else: value

    case :inet.parse_address(String.to_charlist(value)) do
      {:ok, address} -> address
      {:error, _} -> raise "#{name} is not an IP address: #{inspect(value)}"
    end
  end

  # START_AUTH=off / START_REALM=off: an instance that shares a host with another one leaves
  # the login and realm servers to it (one account login for every instance) and runs only
  # its world server, portal and health API.
  start? = fn name ->
    String.downcase(String.trim(System.get_env(name, ""))) not in ["off", "false", "0", "no"]
  end

  config :bezgelor_auth,
    start_server: start?.("START_AUTH"),
    host: System.get_env("AUTH_HOST", "0.0.0.0"),
    port: port.("AUTH_PORT", 6600)

  config :bezgelor_realm,
    start_server: start?.("START_REALM"),
    host: System.get_env("REALM_HOST", "0.0.0.0"),
    port: port.("REALM_PORT", 23115),
    realm_id: String.to_integer(System.get_env("REALM_ID", "1")),
    realm_name: System.get_env("REALM_NAME", "Bezgelor"),
    label_in_name: System.get_env("REALM_LABEL_IN_NAME", "1") not in ["0", "false"]

  # WORLD_PUBLIC_ADDRESS: the IPv4 address the realm server hands to clients for the world
  # server (the protocol carries it as four bytes, so it must be an IPv4 address, not a name).
  # Required in production: the 127.0.0.1 default would send every remote player to their own
  # machine.
  public_address =
    case String.trim(System.get_env("WORLD_PUBLIC_ADDRESS", "")) do
      "" ->
        raise """
        environment variable WORLD_PUBLIC_ADDRESS is missing: set it to the server's public
        IPv4 address (the address players' clients reach the world server on).
        """

      address ->
        case :inet.parse_ipv4strict_address(String.to_charlist(address)) do
          {:ok, _} -> address
          {:error, _} -> raise "WORLD_PUBLIC_ADDRESS must be an IPv4 address: #{inspect(address)}"
        end
    end

  config :bezgelor_world,
    host: System.get_env("WORLD_HOST", "0.0.0.0"),
    port: port.("WORLD_PORT", 24000),
    public_address: public_address

  # The REST API with GET /health (BezgelorApi). API_IP=127.0.0.1 keeps it on the host.
  config :bezgelor_api,
    port: port.("API_PORT", 4002),
    ip: ip.("API_IP", "0.0.0.0")

  # The admin API (BezgelorApi.Admin.Router): a few game-master actions for tools on this host, on
  # 127.0.0.1 only. Off unless ADMIN_API_TOKEN (32+ characters) and ADMIN_API_ACCOUNT_ID are set.
  admin_account_id =
    case Integer.parse(System.get_env("ADMIN_API_ACCOUNT_ID", "")) do
      {id, ""} when id > 0 -> id
      _ -> nil
    end

  config :bezgelor_api, :admin,
    token: System.get_env("ADMIN_API_TOKEN"),
    account_id: admin_account_id,
    port: port.("ADMIN_API_PORT", 4004)

  # Email: Resend (https://resend.com) through Swoosh. The sending domain's DNS records come
  # from Resend's dashboard (docs/deploy/README.md).
  config :bezgelor_portal, BezgelorPortal.Mailer,
    api_key:
      required_env.("RESEND_API_KEY", """
      environment variable RESEND_API_KEY is missing (the Resend API key the portal
      sends its account emails with).
      """)
end
