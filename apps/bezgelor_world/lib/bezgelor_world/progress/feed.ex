defmodule BezgelorWorld.Progress.Feed do
  @moduledoc """
  Achievements, titles and reputation consume the event stream (F12): there
  is no separate progression feed.

  Game code emits stream events (`Bezgelor.Events.emit/2`); this module is a
  `:telemetry` handler on the stream events that can count towards
  something. It runs in the emitting process and turns each event into the
  tracker message the engine understands (`BezgelorWorld.Progress`, "Events"),
  delivered with `Progress.publish/2`: a Registry lookup and a send, never a
  wait, dropped when the character has no tracker.

  | Stream event | Tracker event | To |
  |---|---|---|
  | `combat.kill` | `{:kill, creature_id, faction, {world_id, world_zone_id}}` | the actor and every participant (the credited characters) |
  | `quest.completed` | `{:quest_complete, quest_id}` | actor |
  | `character.level_up` | `{:level, level}` | actor |
  | `zone.entered` | `{:zone_entered, [world_zone_id \\| parents], world_id}` | actor |
  | `path.mission_completed` | `{:path_mission_completed, path, mission_type}` | actor |
  | `path.level_up` | `{:path_level, path, level}` | actor |
  | `path.changed` | `{:path_changed, path}` | actor |
  | `currency.changed`, gains from loot, quests, group kills and script rewards (public events, challenges) | `{:currency, currency_type, amount}` | actor |
  | `currency.changed` of an account currency, a gain | `{:account_currency, account_currency_type, collected in all}` | the character the account plays |
  | `item.acquired` from loot | `{:loot, item_id, count, quality}` | actor |
  | `item.acquired`, any source | `{:item_acquired, item_id}` | actor |
  | `taxi.flight` | `{:taxi_node, origin}`, `{:taxi_node, destination}` | actor |
  | `group.joined` | `{:group_joined}` | actor |
  | `social.emote` | `{:emote, creature_id, emote_id}` | actor |
  | `public_event.finished` (with a tier) | `{:public_event, id, tier}` | actor |
  | `challenge.completed` | `{:challenge, id, tiers, first_gold?}` | actor |
  | `challenge.medal`, the first gold of a challenge | `{:challenge_gold, id}` | actor |
  | `path.mission_completed` (also) | `{:path_mission_done, path_mission_id}` (Galactic Archive) | actor |
  | `guild.joined` | `{:guild_joined, type}` | actor |
  | `housing.plug_placed` by the owner (not a GM command) | `{:housing_plugs, [plug_item_id], different}` | actor |
  | `housing.neighbour_added` | `{:housing_neighbour}` | both neighbours |
  | `housing.entered` | `{:housing_visitors, n}`, the players there who are not the owner | the residence's owner |
  | `housing.decor_acquired`, bought from the housing vendor by the owner | `{:housing_decor_bought, count}` | actor |

  Rewards that *grant* progression (a quest's title or reputation, a spell's
  title) are commands, not observations, and still go straight to the tracker
  with `Progress.publish/2` (`{:title_grant, id}`, `{:reputation_gain, ...}`);
  the tracker then emits `title.granted` / `reputation.changed`.
  """

  alias Bezgelor.Events.Taxonomy
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.AccountCurrency

  @handler "bezgelor-progress-feed"

  @events ~w(combat_kill quest_completed character_level_up zone_entered path_mission_completed
             path_level_up path_changed currency_changed item_acquired taxi_flight group_joined
             social_emote public_event_finished challenge_completed challenge_medal guild_joined
             housing_plug_placed housing_neighbour_added housing_entered housing_decor_acquired)a

  # Currency gains that count as "earned" for achievements (never spending, mail or admin grants).
  @earned_sources [:loot, :quest, :reward, :group_kill]

  @doc "Attach the handler (world application start). Idempotent."
  @spec attach() :: :ok
  def attach do
    by_event = Map.new(@events, &{Taxonomy.telemetry_event(&1), &1})
    :telemetry.detach(@handler)
    :ok = :telemetry.attach_many(@handler, Map.keys(by_event), &__MODULE__.handle_event/4, by_event)
  end

  @doc false
  def handle_event(event, _measurements, meta, by_event) do
    for {cid, msg} <- translate(Map.fetch!(by_event, event), meta), do: Progress.publish(cid, msg)
    :ok
  end

  @doc """
  The tracker messages a stream event becomes, as `[{character_id, event}]`. Pure, save a gain of an account currency:
  what the account has collected in all is read from the ledger, which the event's sender has just written.
  """
  @spec translate(atom(), map()) :: [{integer(), tuple()}]
  def translate(:combat_kill, %{creature_id: creature_id} = m) do
    for cid <- Enum.uniq([m[:character_id] | List.wrap(m[:participant_character_ids])]), is_integer(cid),
        do: {cid, {:kill, creature_id, m[:faction], {m[:world_id], m[:world_zone_id]}}}
  end

  def translate(:quest_completed, %{character_id: cid, quest_id: q}), do: [{cid, {:quest_complete, q}}]
  def translate(:character_level_up, %{character_id: cid, level: l}), do: [{cid, {:level, l}}]

  def translate(:zone_entered, %{character_id: cid, world_zone_id: z, world_id: w} = m) do
    zones = if is_integer(z) and z > 0, do: [z | List.wrap(m[:parents])], else: []
    [{cid, {:zone_entered, zones, w}}]
  end

  # (Lore: the Galactic Archive opens Scientist entries for particular missions.)
  def translate(:path_mission_completed, %{character_id: cid, path: p, mission_type: t} = m),
    do: [{cid, {:path_mission_completed, p, t}}] ++ if(m[:path_mission_id], do: [{cid, {:path_mission_done, m.path_mission_id}}], else: [])

  def translate(:guild_joined, %{character_id: cid, type: type}), do: [{cid, {:guild_joined, type}}]

  def translate(:path_level_up, %{character_id: cid, path: p, level: l}), do: [{cid, {:path_level, p, l}}]
  def translate(:path_changed, %{character_id: cid, path: p}), do: [{cid, {:path_changed, p}}]

  def translate(:currency_changed, %{character_id: cid, amount: a, source: source} = m)
      when is_integer(a) and a > 0 and source in @earned_sources,
      do: [{cid, {:currency, m[:currency_type] || m[:currency_id], a}}]

  def translate(:currency_changed, %{
        account: true,
        account_id: account,
        currency_id: currency,
        amount: amount
      })
      when is_integer(amount) and amount > 0,
      do: AccountCurrency.gained(account, currency)

  def translate(:item_acquired, %{character_id: cid, item_id: item} = m) when is_integer(cid) do
    loot = if m[:source] == :loot, do: [{cid, {:loot, item, m[:amount], m[:quality]}}], else: []
    loot ++ [{cid, {:item_acquired, item}}]
  end

  def translate(:taxi_flight, %{character_id: cid, taxi_node_id: from, destination: to}),
    do: [{cid, {:taxi_node, from}}, {cid, {:taxi_node, to}}]

  def translate(:group_joined, %{character_id: cid}), do: [{cid, {:group_joined}}]

  def translate(:social_emote, %{character_id: cid, creature_id: c, emote_id: e}), do: [{cid, {:emote, c, e}}]

  def translate(:public_event_finished, %{character_id: cid, public_event_id: id, tier: tier}) when is_integer(tier),
    do: [{cid, {:public_event, id, tier}}]

  def translate(:challenge_completed, %{character_id: cid, challenge_id: id, tiers: tiers} = m),
    do: [{cid, {:challenge, id, tiers, Map.get(m, :first_gold, false)}}]

  def translate(:challenge_medal, %{character_id: cid, challenge_id: id, first_gold: true}),
    do: [{cid, {:challenge_gold, id}}]

  def translate(:housing_plug_placed, %{source: :owner, character_id: cid, plug_item_id: plug, different: n}),
    do: [{cid, {:housing_plugs, [plug], n}}]

  def translate(:housing_neighbour_added, %{character_id: cid, neighbour_character_id: other}),
    do: [{cid, {:housing_neighbour}}, {other, {:housing_neighbour}}]

  def translate(:housing_entered, %{owner_character_id: owner, visitors: n}) when is_integer(owner) and n > 0,
    do: [{owner, {:housing_visitors, n}}]

  # A purchase for one's own house: decor without a price is not bought, and a roommate's is for another's house.
  def translate(:housing_decor_acquired, %{source: :vendor, paid: true, relation: :owner, character_id: cid, count: n}),
    do: [{cid, {:housing_decor_bought, n}}]

  def translate(_name, _meta), do: []
end
