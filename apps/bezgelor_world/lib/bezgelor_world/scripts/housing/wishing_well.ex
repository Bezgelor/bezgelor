defmodule BezgelorWorld.Scripts.Housing.WishingWell do
  @moduledoc """
  The Wishing Well (HousingPlugItem 213, a 1x1 plot plug; GitHub #1020): "This Wishing Well is guaranteed to grant
  wishes!" A finished plug stands the Wishing Well unit (Creature2 39042) in its fountain
  (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research: `docs/research/2026-12-21-housing-wishing-well.md`.

  **From the client tables** (reference):

    * The well is used with Activate (Spell4 116, 2 s, "Using the Wishing Well", 10 m).
    * Spell4 41219 "Housing - 1x1 Wishing Well - Action bar" is an ActionBarSet of ActionBarShortcutSet 369, the
      wish bar: Wish for Love (41210), Wish for Riches (41214) and Wish for Fame (41215), each a "Coin Toss" at
      the well (10 m, a 10 s cooldown, no cost, a coin thrown into the fountain), and Cancel (71488). Besides the
      coin, each wish is a RavelSignal to retail's server script: what a wish brought was the server's.
    * The units and texts that script used are in the client, all named "Housing - 1x1 Wishing Well": for Love
      the Friendly Skug (39043) and the letters of a Secret Admirer (39104) and an Old Flame (39105); for Fame the
      letter of a Fan (39107), two Groupies (39117, 39118) with ten lines and a Psychotic Stalker (39120,
      hostile, levels 1 to 50) with a threat, four dying lines and a line for when he wins; for Riches the
      letter of the Protostar Credit Bureau (39106, "your account has received a significant increase"), two
      gold piles (48464, 48465) and a chest (48470).

  **What players saw** (reference): a player's comment on the well's archived Jabbithole page says Love
  "summons a Friendly Skug pet to follow you around while at your house", Riches "gave 75 copper" and Fame
  brought a mail from a "Fan"; a recording shows the wish bar and a Secret Admirer's letter after a wish.

  **Designed** (docs/design/designed-values.md, "Wishing Well"): a wish brings one of its three outcomes, the
  first two 40% each and the last 20% (`outcome/2`); one wish a day for each character (`Housing.Wishes`);
  the bar goes once a wish is made, or with the plug, and the well says what its buttons are for as it shows it.
  Love: the Skug follows the player while they stay in the residence, or a
  letter (the Old Flame's is the 20%). Fame: the Fan's letter, a Groupie who follows for three minutes and
  says a line every 20 s, or the Stalker (20%), who comes at the player at their level for two minutes. Riches:
  the Credit Bureau's letter with the 75 copper, a gold pile (1 silver, or 2 silver 50 copper for the large
  one) or the chest (5 silver, 20%); a pile or the chest stands by the player for a minute and the money is
  paid at once. Logs `[Script] WishingWell`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Housing.Wishes
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @well 39_042
  @bar 41_219
  @wishes %{41_210 => :love, 41_214 => :riches, 41_215 => :fame}
  @cancel 71_488

  @skug 39_043
  @groupie_1 39_117
  @groupie_2 39_118
  @stalker 39_120
  @gold_pile_0 48_464
  @gold_pile_1 48_465
  @chest 48_470
  # Simple collidable (Creature2 CreationTypeEnum 20), as the gold piles and the chest are created.
  @treasure_entity_type 32
  @friendly 219

  # A letter: {sender (Creature2), subject, message} (the later copies of the client's texts).
  @letters %{
    secret_admirer: {39_104, 414_915, 414_916},
    old_flame: {39_105, 414_918, 414_919},
    credit_bureau: {39_106, 414_928, 414_929},
    fan: {39_107, 414_931, 414_932}
  }

  @groupie_lines [
    359_705,
    359_706,
    359_707,
    359_708,
    359_716,
    359_719,
    359_720,
    359_723,
    359_724,
    359_725
  ]
  @stalker_threat 359_736
  @stalker_dying [359_737, 359_738, 359_739, 359_740]
  @stalker_wins 359_741

  # Reference: the 75 copper a player was given.
  @letter_credits 75
  # Designed.
  @treasure_credits %{@gold_pile_0 => 100, @gold_pile_1 => 250, @chest => 500}
  @groupie_ms 180_000
  @chatter_ms 20_000
  @stalker_ms 120_000
  @stalker_distance 8.0
  @treasure_ms 60_000
  @treasure_distance 1.5
  @refusal "The Wishing Well has granted your wish for today. Come back tomorrow."
  @invitation "Make a wish: toss a coin for Love, Riches or Fame with the buttons of the bar below."

  # Designed: as the Raving Ravenok's trail (`BezgelorWorld.Scripts.RavingRavenok`).
  @follow_ms 500
  # How long followers wait for a player who is away (the house's door reloads the residence; one whose reload never ends
  # does not come back): designed.
  @away_ms 60_000
  @follow_slack 2.0
  @follow_speed 9.0
  @follow_keep [skug: 2.5, groupie: 4.0]
  # A follower farther off than this (m) does not walk: the player went through the house's door, whose rooms are far
  # from the plots.
  @follow_lost 40.0

  @tame %{passive: true, invulnerable: true}

  @doc "The well's Creature2 id."
  def well, do: @well

  @doc "The wish bar's Spell4 (ActionBarSet of ActionBarShortcutSet 369)."
  def bar, do: @bar

  @doc "The wish of a Coin Toss spell (`:love`, `:riches`, `:fame`), or nil."
  def wish(spell4_id), do: Map.get(@wishes, spell4_id)

  @doc "The bar's Cancel spell."
  def cancel, do: @cancel

  @doc "The letters' senders and texts: `%{outcome => {creature_id, subject_text_id, message_text_id}}`."
  def letters, do: @letters

  @doc "The credits of a gold pile or the chest (Creature2 id), and of the Credit Bureau's letter."
  def credits(:letter), do: @letter_credits
  def credits(creature_id), do: Map.fetch!(@treasure_credits, creature_id)

  @doc "The whisper of a well to a character who has made the day's wish."
  def refusal, do: @refusal

  @doc "The whisper of a well that shows its wish bar."
  def invitation, do: @invitation

  @doc """
  What a wish brings for a roll in [0, 1): the first two of its outcomes below 0.4 and 0.8, the last above.
  Riches' gold pile is the small one below 0.6.
  """
  @spec outcome(:love | :riches | :fame, float()) :: atom()
  def outcome(:love, roll) when roll < 0.4, do: :skug
  def outcome(:love, roll) when roll < 0.8, do: :secret_admirer
  def outcome(:love, _roll), do: :old_flame
  def outcome(:fame, roll) when roll < 0.4, do: :fan
  def outcome(:fame, roll) when roll < 0.8, do: :groupie
  def outcome(:fame, _roll), do: :stalker
  def outcome(:riches, roll) when roll < 0.4, do: :credit_bureau
  def outcome(:riches, roll) when roll < 0.6, do: :gold_pile_0
  def outcome(:riches, roll) when roll < 0.8, do: :gold_pile_1
  def outcome(:riches, _roll), do: :chest

  # -- the well -------------------------------------------------------------------------------------------

  # A use of the well shows the wish bar, unless the day's wish is made. The bar goes with the well.
  @impl true
  def on_activate(
        %{guid: player, character_id: cid},
        %{creature_id: @well, guid: well},
        kind,
        ctx
      )
      when kind in [:activate, :plain] do
    if is_integer(cid) and Wishes.wished?(cid) do
      [{:whisper, well, player, @refusal}]
    else
      # The bar takes the place of the house's own buttons, so the well says that it is there: once, not at each use.
      told =
        if Context.has_aura?(ctx, player, @bar),
          do: [],
          else: [{:whisper, well, player, @invitation}]

      told ++ [{:apply_aura, player, @bar}, PlugUnits.watch_bar(player, @bar, well)]
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # A wish was made (`Coins`): what it brings.
  @impl true
  def on_signal(:wish, %{player: player, wish: wish, roll: roll} = data, ctx) do
    case Context.player(ctx, player) do
      %{} = view ->
        outcome = outcome(wish, roll)
        log = {:log, :info, "#{view.name} wished for #{wish}: #{outcome}"}
        [log | grant(outcome, view, Map.get(data, :well), ctx)]

      nil ->
        :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # -- what a wish brings ---------------------------------------------------------------------------------

  defp grant(letter, %{guid: player}, _well, _ctx)
       when letter in [:secret_admirer, :old_flame, :credit_bureau, :fan] do
    {sender, subject, message} = Map.fetch!(@letters, letter)
    credits = if letter == :credit_bureau, do: [credits: @letter_credits], else: []

    [
      {:mail, player,
       [sender: {:creature, sender}, subject_text_id: subject, message_text_id: message] ++
         credits}
    ]
  end

  defp grant(:skug, %{guid: player, position: at}, well, ctx) do
    if Context.spawned(ctx, {:skug, player}) != [],
      do: [],
      else: follower(@skug, {:skug, player}, away(at, well_at(ctx, well, at), 2.5), player)
  end

  defp grant(:groupie, %{guid: player, position: at}, well, ctx) do
    if Context.spawned(ctx, {:groupie, player}) != [] do
      []
    else
      tag = {:groupie, player}
      groupie = if :rand.uniform(2) == 1, do: @groupie_1, else: @groupie_2

      follower(groupie, tag, away(at, well_at(ctx, well, at), 4.0), player) ++
        [
          {:say, {:spawned, tag}, {:line, Enum.random(@groupie_lines)}},
          {:timer, {:chatter, player}, @chatter_ms},
          {:timer, {:groupie_leaves, player}, @groupie_ms}
        ]
    end
  end

  defp grant(:stalker, %{guid: player, position: at, level: level}, well, ctx) do
    if Context.spawned(ctx, {:stalker, player}) != [] do
      []
    else
      tag = {:stalker, player}

      [
        {:spawn, @stalker, away(at, well_at(ctx, well, at), @stalker_distance),
         tag: tag, level: level || 1, aggro: true},
        {:fixate, {:spawned, tag}, player, @stalker_ms},
        {:say, {:spawned, tag}, {:line, @stalker_threat}},
        {:timer, {:stalker_leaves, player}, @stalker_ms}
      ]
    end
  end

  defp grant(treasure, %{guid: player, position: at}, well, ctx)
       when treasure in [:gold_pile_0, :gold_pile_1, :chest] do
    creature_id =
      Map.fetch!(%{gold_pile_0: @gold_pile_0, gold_pile_1: @gold_pile_1, chest: @chest}, treasure)

    tag = {:treasure, player}

    despawn(ctx, tag) ++
      [
        {:spawn, creature_id, toward(at, well_at(ctx, well, at), @treasure_distance),
         tag: tag, entity_type: @treasure_entity_type, faction: @friendly},
        {:set_flags, {:spawned, tag}, Map.put(@tame, :untargetable, true)},
        {:give_credits, player, credits(creature_id)},
        {:timer, {:treasure_gone, player}, @treasure_ms}
      ]
  end

  defp follower(creature_id, tag, at, player) do
    [
      {:spawn, creature_id, at, tag: tag, faction: @friendly},
      {:set_flags, {:spawned, tag}, @tame},
      {:timer, {:follow, player}, @follow_ms}
    ]
  end

  # -- timers ---------------------------------------------------------------------------------------------

  # (The house's door reloads the residence: the player is away for a moment, and their followers wait. The timer's data is how
  # long they have waited.)
  @impl true
  def on_timer({:follow, player}, waited, ctx) do
    waited = if is_integer(waited), do: waited, else: 0

    case {followers(ctx, player), Context.player(ctx, player)} do
      {[], _} ->
        :ok

      {followers, %{position: at}} ->
        List.wrap(follow(ctx, player, at, followers)) ++ [{:timer, {:follow, player}, @follow_ms}]

      {_, _} when waited >= @away_ms ->
        Enum.flat_map(Keyword.keys(@follow_keep), &despawn(ctx, {&1, player})) ++ [{:cancel_timer, {:chatter, player}}]

      _ ->
        [{:timer, {:follow, player}, @follow_ms, waited + @follow_ms}]
    end
  end

  def on_timer({:chatter, player}, _data, ctx) do
    if Context.spawned(ctx, {:groupie, player}) == [],
      do: :ok,
      else: [
        {:say, {:spawned, {:groupie, player}}, {:line, Enum.random(@groupie_lines)}},
        {:timer, {:chatter, player}, @chatter_ms}
      ]
  end

  def on_timer({:groupie_leaves, player}, _data, ctx),
    do: despawn(ctx, {:groupie, player}) ++ [{:cancel_timer, {:chatter, player}}]

  def on_timer({:stalker_leaves, player}, _data, ctx), do: despawn(ctx, {:stalker, player})
  def on_timer({:treasure_gone, player}, _data, ctx), do: despawn(ctx, {:treasure, player})
  def on_timer({:bar, player, bar}, well, ctx), do: PlugUnits.bar_watched(ctx, player, bar, well)
  def on_timer(_name, _data, _ctx), do: :ok

  # -- the Stalker's end, the player's leaving ------------------------------------------------------------

  # The Stalker falls (one of his dying lines), or wins (his line, and he goes).
  @impl true
  def on_unit_death(%{type: :creature, creature_id: @stalker, guid: guid}, _killer, _ctx),
    do: [{:say, guid, {:line, Enum.random(@stalker_dying)}}]

  def on_unit_death(%{type: :player, guid: player}, killer, ctx) when is_integer(killer) do
    if killer in Context.spawned(ctx, {:stalker, player}),
      do: [{:say, killer, {:line, @stalker_wins}}, {:timer, {:stalker_leaves, player}, 3_000}],
      else: :ok
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # Whatever a wish brought stays in the residence: it goes when the player leaves it (a reload in the same
  # instance keeps it), and so does the wish bar.
  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    gone =
      Enum.flat_map([:skug, :groupie, :stalker, :treasure], &despawn(ctx, {&1, player})) ++
        for name <- [:follow, :chatter, :groupie_leaves, :stalker_leaves, :treasure_gone],
            do: {:cancel_timer, {name, player}}

    bar = if Context.has_aura?(ctx, player, @bar), do: [{:remove_aura, player, @bar}], else: []
    gone ++ bar
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- helpers --------------------------------------------------------------------------------------------

  @doc false
  # The well a player wished at: the cast's unit, else the nearest well of the zone.
  def nearest_well(ctx, targets, at) do
    wells = Enum.map(Context.creatures(ctx, @well), &{&1.guid, &1.position})

    case Enum.find(wells, fn {guid, _} -> guid in targets end) do
      {guid, _} ->
        guid

      nil ->
        with {guid, _} <-
               Enum.min_by(wells, fn {_, p} -> Context.distance(p, at) end, fn -> nil end),
             do: guid
    end
  end

  defp well_at(ctx, well, at) do
    case is_integer(well) && Context.creature(ctx, well) do
      %{position: p} -> p
      _ -> at
    end
  end

  # The units that follow the player: which each is, the unit and the distance it keeps.
  defp followers(ctx, player) do
    for {kind, keep} <- @follow_keep,
        [unit] <- [Context.spawned(ctx, {kind, player})],
        do: {kind, unit, keep}
  end

  # Each walks up behind the player when it falls back, or is beside them again when it was left behind.
  defp follow(ctx, player, {px, py, pz} = at, followers) do
    Enum.flat_map(followers, fn {kind, unit, keep} ->
      with %{position: {x, y, z} = from, creature_id: creature_id} <- Context.creature(ctx, unit),
           distance when distance >= keep + @follow_slack <- Context.distance(from, at) do
        if distance > @follow_lost do
          tag = {kind, player}

          [
            {:despawn, unit},
            {:spawn, creature_id, {px + keep, py, pz},
             tag: tag, faction: @friendly, keep_height: true},
            {:set_flags, {:spawned, tag}, @tame}
          ]
        else
          k = keep / distance
          to = {px + (x - px) * k, py + (y - py) * k, pz + (z - pz) * k}
          [{:move_to, unit, to, @follow_speed}]
        end
      else
        _ -> []
      end
    end)
  end

  # A point `d` metres from `at`, away from `from` (on the level), or toward it (`toward/3`).
  @doc false
  def away(at, from, d), do: along(at, from, -d)

  @doc false
  def toward(at, to, d), do: along(at, to, d)

  defp along({x, y, z}, {fx, _fy, fz}, d) do
    {dx, dz} = {fx - x, fz - z}
    len = :math.sqrt(dx * dx + dz * dz)
    {ux, uz} = if len < 0.01, do: {1.0, 0.0}, else: {dx / len, dz / len}
    {x + ux * d, y, z + uz * d}
  end

  defp despawn(ctx, tag),
    do: if(Context.spawned(ctx, tag) == [], do: [], else: [{:despawn, {:spawned, tag}}])

  defmodule Coins do
    @moduledoc """
    The wish bar's buttons (`BezgelorWorld.Scripts.Housing.WishingWell`): a Coin Toss with the bar shown takes
    the day's wish (`Housing.Wishes.claim/1`), puts the bar away and tells the residence's script what was
    wished for, with its roll; Cancel puts the bar away.
    """
    use BezgelorWorld.Script, spell: [41_210, 41_214, 41_215, 71_488]

    alias BezgelorWorld.Housing.Wishes
    alias BezgelorWorld.Script.Context
    alias BezgelorWorld.Scripts.Housing.WishingWell

    @impl true
    def on_cast(player, spell4_id, targets, ctx) do
      bar = WishingWell.bar()

      cond do
        spell4_id == WishingWell.cancel() ->
          [{:remove_aura, player, bar}]

        WishingWell.wish(spell4_id) == nil or not Context.has_aura?(ctx, player, bar) ->
          :ok

        true ->
          wish(player, WishingWell.wish(spell4_id), targets, ctx)
      end
    end

    defp wish(player, wish, targets, ctx) do
      case Context.player(ctx, player) do
        %{character_id: cid, position: at} when is_integer(cid) ->
          well = WishingWell.nearest_well(ctx, targets, at)
          put_away = {:remove_aura, player, WishingWell.bar()}

          case Wishes.claim(cid) do
            :ok ->
              [
                put_away,
                {:signal, :map, :wish,
                 %{player: player, wish: wish, roll: :rand.uniform(), well: well}}
              ]

            :already ->
              [
                put_away
                | if(well, do: [{:whisper, well, player, WishingWell.refusal()}], else: [])
              ]
          end

        _ ->
          :ok
      end
    end
  end
end
