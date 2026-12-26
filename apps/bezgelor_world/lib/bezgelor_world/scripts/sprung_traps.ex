defmodule BezgelorWorld.Scripts.SprungTraps do
  @moduledoc """
  Traps whose closing part is a second unit. The trap itself is an invisible box that wears its open look as an
  attached picture, and its Creature2 animation priority wins over the StandStates and emotes that would close
  it (WildStar64.exe 0x14046e720). The client has a second creature for the part that closes, with the
  same model as its own body. As the trap's spell takes a player, that part comes up around them, one for each player,
  and it goes with the spell's hold: when that ends, or before it when the player is freed, dies, is moved away or
  leaves the zone. It is there to be seen only: nothing hits it, it hits nobody and gives nothing.

  | Trap | Spell | The part that closes |
  |---|---|---|
  | Wilderrun Trap (49808, Giant's Wall) | 47818 | Wilderrun Trap - Spell Effect (49811) |

  Derived: the pair (its name, its model, and a captured 49811 that stands 4 m from a captured trap; no table links
  them) and its poses, which are the model's: StandState 3 has it in the ground, 4 has it rise in one second (animation
  1109) and stay up (1120). Designed: that it stands where the player was caught, for the whole hold, and the quarter of a
  second between the two poses (a client that gets both at once may show no movement). docs/design/designed-values.md,
  "Hazards".

  The trap casts its spell by itself (`BezgelorWorld.Zone.Hazards`); this only shows it.
  """
  use BezgelorWorld.Script, creature: [49_808]

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerUnitInUse
  alias BezgelorWorld.Script.Context

  # Creature2 id of the trap => its spell and the Creature2 id of the part that closes.
  @traps %{49_808 => %{spell: 47_818, body: 49_811}}

  # CCState Disable: how the traps hold a player.
  @disabled 12

  # StandStates of the part that closes.
  @open 3
  @shut 4

  # It rises this long after it came, and is looked at again as often: does the trap still hold its player there?
  @look_ms 250
  @beside 3.0
  @seen_from 150.0

  # Spell4Effects effectType CCStateSet: the row that holds the player.
  @cc_state_set 0x04

  @doc "The traps: Creature2 id => `%{spell: spell4_id, body: creature2_id}`."
  def traps, do: @traps

  @impl true
  def on_spell_hit(spell4_id, hit, ctx) do
    with %{creature_id: trap} <- Context.owner(ctx),
         %{spell: ^spell4_id, body: body} <- @traps[trap],
         hold when hold > @look_ms <- hold_ms(spell4_id) do
      hit
      |> Enum.uniq()
      |> Enum.map(&Context.player(ctx, &1))
      |> Enum.reject(&(&1 == nil or closed(ctx, &1.guid) != nil))
      |> Enum.flat_map(&close(&1, body, %{spell: spell4_id, until: Context.now(ctx) + hold}))
    else
      _ -> :ok
    end
  end

  @impl true
  def on_timer({:look, player}, %{until: until} = catch_, ctx) do
    left = until - Context.now(ctx)

    if left > 0 and held?(ctx, player, catch_.spell) do
      rise =
        if catch_[:risen],
          do: [],
          else: rise(ctx, player)

      rise ++ [{:timer, {:look, player}, min(left, @look_ms), Map.put(catch_, :risen, true)}]
    else
      [{:despawn, {:spawned, {:closed, player}}}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # (its timers go with the script, so what it closed goes too)
  @impl true
  def on_unload(ctx),
    do: for({{:closed, _} = tag, [_ | _]} <- ctx.spawned, do: {:despawn, {:spawned, tag}})

  # It rises, and shows as in use to who sees it: its Creature2 row has an activate spell (29880), which would free
  # nobody.
  defp rise(ctx, player) do
    tag = {:closed, player}

    in_use =
      for guid <- Context.spawned(ctx, tag),
          %{position: at} <- [Context.creature(ctx, guid)],
          viewer <- Context.players_in_range(ctx, at, @seen_from),
          do: {:packet, viewer.guid, %ServerUnitInUse{unit_id: guid, in_use: true}}

    [{:keep_stand_state, {:spawned, tag}, @shut} | in_use]
  end

  defp close(player, body, catch_) do
    tag = {:closed, player.guid}

    [
      {:spawn, body, player.position, tag: tag, ground: true, stand_state: @open},
      {:set_flags, {:spawned, tag},
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, {:spawned, tag}, false},
      {:timer, {:look, player.guid}, @look_ms, catch_}
    ]
  end

  # The part that is closed around this player, or nil.
  defp closed(ctx, player),
    do: ctx |> Context.spawned({:closed, player}) |> Enum.find_value(&Context.creature(ctx, &1))

  # Is the player still in it: alive, held by the trap's spell, and where it closed around them?
  defp held?(ctx, guid, spell4_id) do
    with %{alive?: true, cc_states: states, position: at} <- Context.player(ctx, guid),
         %{position: around} <- closed(ctx, guid) do
      @disabled in states and Context.has_aura?(ctx, guid, spell4_id) and
        Context.distance(at, around) <= @beside
    else
      _ -> false
    end
  end

  # How long the spell holds a player (as the server reads the row, `spell_effect_overrides.json`).
  defp hold_ms(spell4_id) do
    Enum.find_value(Store.get_spell4_effects(spell4_id), 0, fn effect ->
      if effect.effectType == @cc_state_set, do: effect.durationTime
    end)
  end
end
