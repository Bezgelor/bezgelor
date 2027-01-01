defmodule BezgelorBots.Config do
  @moduledoc """
  The bot settings of this server, `config :bezgelor_bots` (docs/design/bot-link.md lists them). What is not set has
  the default here; they are read on each use, so a running server can change them. The numbers are designed values
  (docs/design/designed-values.md, "Bots").
  """

  @defaults %{
    # No bots unless the configuration says so.
    enabled: false,
    link: %{port: 4510, external: false},
    # `total`: bots in the world; `per_owner`: one person's bots in the world; `owned`: one person's bots, online or
    # not. The last two do not hold the operator's own program (the permission `bots.companions`).
    limits: %{total: 600, per_owner: 5, owned: 20, logins_per_s: 2, intents_per_s: 20},
    # `min_warm`: so many bots away from people are always active, whatever the share says.
    activity: %{max_hot: 150, max_warm_share: 0.15, min_warm: 20, throttle: true},
    # How long a bot stays in the world without its program.
    grace_ms: 60_000,
    # Whether a program may give a bot a seed for its dice (`seeds?/1`).
    allow_seed: false,
    sign_in_ms: 5_000,
    heartbeat_ms: 15_000,
    silence_ms: 45_000,
    errors_per_s: 10,
    wrong_tokens_per_min: 10
  }

  @spec get(atom()) :: term()
  def get(key) do
    default = Map.fetch!(@defaults, key)

    case Application.get_env(:bezgelor_bots, key) do
      nil -> default
      value when is_map(default) -> Map.merge(default, Map.new(value))
      value -> value
    end
  end

  @spec get(atom(), atom()) :: term()
  def get(section, key), do: section |> get() |> Map.fetch!(key)

  @spec enabled?() :: boolean()
  def enabled?, do: get(:enabled) == true

  # Known when this is compiled: a release has no Mix.
  @build Mix.env()

  @doc """
  Whether `attach` may carry a `seed` (`BezgelorWorld.BotDice`): with `allow_seed: true`, and never in a production
  build, where somebody could try seeds until one gave lucky rolls.
  """
  @spec seeds?(atom()) :: boolean()
  def seeds?(build \\ @build), do: build != :prod and get(:allow_seed) == true

  @doc "The world's realm id: tokens and bots belong to one."
  @spec realm_id() :: integer()
  def realm_id, do: BezgelorCore.Realm.id()
end
