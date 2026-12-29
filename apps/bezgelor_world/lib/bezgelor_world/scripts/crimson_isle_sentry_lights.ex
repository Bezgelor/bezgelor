defmodule BezgelorWorld.Scripts.CrimsonIsleSentryLights do
  @moduledoc """
  The sentry lights of the Exiles on Crimson Isle (world 870, Creature2 25118 and 25777, "Crimson Isle - Spot Light Flavor -
  1" and "- 2"): six round lights that glide over the ground round Mondo's Beachhead. A Dominion player caught in one is shelled by
  the mortar of the same number (25683 and 25685, "Exile Mortar - Crimson Isle - Flavor - 1" and "- 2"), as a
  [recording of the live game](https://www.youtube.com/watch?v=9Z5Q6JaJTq4&t=48) (2016, 0:51 to 1:02) shows it:

    1. the light stops and turns red (its model's `AP_State0_Idle`, StandState State0), and a panel warns who is in it
       (LocalizedText 221695 and 221696, one for each number);
    2. the mortar fires at the light: Spell4 31318, a phase of 6 s and then a shell at 100 m/s, some 7.5 s in all;
    3. where it lands it casts 63495: who is within 6 m is hurt and knocked down for 2.5 s, and who is alive as they get up
       has "Incoming!" (achievement 3484, `Mortar`). Who has left the circle is spared, and so is an Exile in it;
    4. half a second later the light is gone (the DespawnUnit row of 31318) and comes back, white, after the respawn time of
       its rank.

  The script casts 63495 and takes the light away itself: a creature's Proxy does not wait for its spell's missile, so the
  blast would come 1.6 s before the shell (docs/design/designed-values.md, Hazards).
  """
  use BezgelorWorld.Script, creature: [25_118, 25_777]

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.{Context, SpellRows}
  alias BezgelorWorld.Spell.Missile

  # The light => its mortar and its warning.
  @lights %{25_118 => {25_683, 221_695}, 25_777 => {25_685, 221_696}}

  @dominion 166
  # The circle of the blast (TelegraphDamage 11869), as wide as the light on the recording.
  @reach 6.0

  @shot 31_318
  @shot_range 1_000.0
  @blast 63_495
  # The DespawnUnit row of the shot: its delayTime.
  @gone_ms 500
  @panel_ms 5_000

  # StandState Stand (white) and State0 (red).
  @white 0
  @red 3

  @impl true
  def on_load(_ctx), do: {[], %{spotted?: false}}

  # (looked at each tick, not `on_enter_range`: a light that comes back over a player catches them too)
  @impl true
  def update(_elapsed_ms, ctx) do
    with %{spotted?: false} <- state(ctx),
         %{alive?: true} = light <- Context.owner(ctx),
         [_ | _] = caught <- caught(ctx, light),
         {gun, text} = @lights[light.creature_id],
         %{} = mortar <- mortar(ctx, light, gun) do
      falls_ms = falls_ms(mortar, light)
      panel = ServerStoryPanelCustomShow.new(:default, text, duration_ms: @panel_ms)

      {[
         {:pause_patrol, :self, falls_ms + 2 * @gone_ms},
         {:keep_stand_state, :self, @red},
         {:packet, caught, panel},
         {:cast, mortar.guid, @shot, light.guid, visual_only: true, visual_target: true},
         {:timer, :shell, falls_ms}
       ], %{spotted?: true}}
    else
      _ -> :ok
    end
  end

  @impl true
  def on_timer(:shell, _data, ctx) do
    with %{alive?: true} = light <- Context.owner(ctx),
         {gun, _text} = @lights[light.creature_id],
         %{} = mortar <- mortar(ctx, light, gun) do
      # The shell is meant for the Dominion: the mortar's faction may strike every player.
      spared =
        for %{faction: faction, guid: guid} <- Context.players_in_range(ctx, light.position, 2 * @reach),
            faction != @dominion,
            do: guid

      [{:cast, mortar.guid, @blast, light.guid, spared: spared}, {:timer, :gone, @gone_ms}]
    else
      # The mortar fell before its shell did, or the light is gone already.
      _ -> {[{:keep_stand_state, :self, @white}], %{spotted?: false}}
    end
  end

  # (white once nobody sees it any more: so it comes back)
  def on_timer(:gone, _data, _ctx),
    do: {[{:leave, :self}, {:keep_stand_state, :self, @white}], %{spotted?: false}}

  def on_timer(_name, _data, _ctx), do: :ok

  defp caught(ctx, light) do
    for %{faction: @dominion, arriving?: false, guid: guid} <-
          Context.players_in_range(ctx, light.position, @reach),
        do: guid
  end

  defp mortar(ctx, %{position: {x, _y, z}}, gun) do
    ctx
    |> Context.placed_at(gun, {x, z}, @shot_range)
    |> Enum.map(&Context.creature(ctx, &1))
    |> Enum.find(&match?(%{alive?: true}, &1))
  end

  # From the shot to the blast: the spell's phases, then the shell's flight.
  defp falls_ms(mortar, light),
    do:
      SpellRows.proxy_ms(@shot, @blast) +
        Missile.impact_ms(Store.spell4_timing_missile(@shot), mortar.position, light.position)

  defmodule Mortar do
    @moduledoc """
    What a hit of the mortars' shell (Spell4 63495) is worth: its AchievementAdvance row gives 3484 "Incoming!" ("Survive
    getting hit by mortar fire in Crimson Isle") after 2.5 s to a player who is alive then (prerequisite 22444). The zone does
    not run such a row of a creature's spell, so the script awards it, as `BezgelorWorld.Scripts.NorthernWildsAvalanche` does.
    """
    use BezgelorWorld.Script, creature: [25_683, 25_685]

    alias BezgelorWorld.Script.Context

    @blast 63_495
    @incoming 3484
    @survived_ms 2_500

    @impl true
    def on_spell_hit(@blast, hit, ctx),
      do:
        for(
          guid <- hit,
          Context.player(ctx, guid) != nil,
          do: {:timer, {:survived, guid}, @survived_ms}
        )

    def on_spell_hit(_spell4_id, _hit, _ctx), do: :ok

    @impl true
    def on_timer({:survived, player}, _data, ctx) do
      if match?(%{alive?: true}, Context.player(ctx, player)),
        do: [{:award, player, @incoming}],
        else: :ok
    end

    def on_timer(_name, _data, _ctx), do: :ok
  end
end
