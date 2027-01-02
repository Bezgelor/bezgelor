defmodule BezgelorWorld.Scripts.BombBeacon do
  @moduledoc """
  The Bomb Beacon (Spell4 47427), the quest ability of "Bomb Threat" (8896, Fool's Hope in Wilderrun; GitHub #5035): what
  its RavelSignal had retail's server script do.

  The explosives (49672) are in nobody's view (`BezgelorWorld.Zone.VisibilityGates`). The cast finds the nearest one in
  reach that the player has not found yet (`BezgelorWorld.Quest.ZoneAbilities`), and then:

    * the client's line "Explosives detected! Bomb Squad incoming." (text 446835) is on the screen for 5 s, as in a retail
      recording (2015-03-09, docs/design/designed-values.md);
    * the explosive stands there for the finder alone, for 12 s, and goes. The copy is the client's second Hidden Explosive
      (49899, the same model), which the step does not count, so nothing can be done with it twice;
    * the step counts.

  Ours (docs/design/designed-values.md, "Bomb Beacon"): the copy and its time. In the recording a Demolitions Expert comes
  to the place and the step counts some 12 s after the scan; the expert is not modelled, and the step counts at once.
  """
  use BezgelorWorld.Script, spell: 47_427

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context

  @hidden 49_672
  @found 49_899
  @detected 446_835
  @panel_ms 5_000
  @shown_ms 12_000

  @impl true
  def on_cast(player, _spell4_id, [unit | _], ctx) do
    case Context.creature(ctx, unit) do
      %{creature_id: @hidden, position: at} ->
        tag = {:found, player, unit}

        [
          {:packet, player,
           ServerStoryPanelCustomShow.new(:default, @detected, duration_ms: @panel_ms)},
          {:spawn, @found, at, only_for: player, tag: tag, credit: false, keep_height: true},
          {:timer, tag, @shown_ms},
          {:use_unit, player, unit},
          {:spent, player, unit}
        ]

      _ ->
        :ok
    end
  end

  def on_cast(_player, _spell4_id, _nothing_found, _ctx), do: :ok

  @impl true
  def on_timer({:found, _player, _unit} = tag, _data, ctx) do
    if Context.spawned(ctx, tag) != [], do: [{:despawn, {:spawned, tag}}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
