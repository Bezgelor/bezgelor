defmodule BezgelorWorld.Scripts.ModelSkyplot do
  @moduledoc """
  Protostar's Model Skyplot in the New Player Experience (world 3460, "A Claim to Stake" 10525 Exile / 10526 Dominion):
  the clones the player talks to say a line about housing, and three of the four kinds show what they talk about.

  The objectives (TalkTo and TalkTo's target group) carry nothing but the count, and the clones' Creature2 rows have
  neither a gossip set nor an activate spell, so what a talk does was the server's:

    * **Lines**: LocalizedText 749805-749855, which no extracted table names. Which clone says which is read from their
      subject and their order (derived).
    * **Sky Specialist** and **Music Manager**: "NPEU - Part 4 - Housing - Skybox Change" (85631) and "Music Change"
      (85632), a visual of 30 s on the player.
    * **Decorations Expert**: each stands beside a "Decor Demo - Swaps Visuals" (73690). Six spells ("Housing Decor
      Statue Example - 1" to "Garden Arch Example - 6") disguise it as a piece of decor;
      the server sends a creature's new model itself (`:keep_display`).
    * **Landscape Architect** ("Summon Housing Plot"): the client's tables name no spell for the plots, so only a line.

  A random line and a random other decor each time, and one answer in `quiet_ms/0` for each clone, are designed
  (docs/design/designed-values.md, "New player experience and tutorials (NPE)").
  """
  use BezgelorWorld.Script, creature: [73_422, 73_662, 73_663, 73_664]

  alias BezgelorWorld.Script.Context

  @architect 73_422
  @decorator 73_662
  @sky 73_663
  @music 73_664

  @lines %{
    @architect => [749_805, 749_806, 749_808, 749_810, 749_811, 749_816],
    @decorator => [749_851, 749_852, 749_853, 749_854, 749_855],
    @sky => [749_841, 749_842, 749_843, 749_844, 749_845],
    @music => [749_846, 749_847, 749_848, 749_849, 749_850]
  }

  @sky_change 85_631
  @music_change 85_632

  @decor_demo 73_690
  # The spell of each decor and the Creature2 its Disguise row (dataBits02) names.
  @decor %{
    85_662 => 73_710,
    85_672 => 73_711,
    85_673 => 73_712,
    86_878 => 74_820,
    86_879 => 74_821,
    86_880 => 74_822
  }
  # An expert's own demo stands 3 to 7 units from them, the next expert's further off.
  @demo_range 10.0

  @quiet_ms 3_000

  @doc "The lines of a clone, LocalizedText ids by Creature2 id."
  def lines, do: @lines

  @doc "The spells that disguise the decor demo, and the Creature2 each makes of it."
  def decor, do: @decor

  @doc "How long a clone that has answered stays quiet."
  def quiet_ms, do: @quiet_ms

  @impl true
  def on_activate(player, %{creature_id: id} = unit, kind, ctx)
      when is_map_key(@lines, id) and kind in [:interact, :activate, :plain] do
    now = Context.now(ctx)
    s = Context.state(ctx) || %{quiet_until: now, decor: nil}

    if now >= s.quiet_until do
      {shown, decor} = show(id, player, unit, s.decor, ctx)

      {[{:say, :self, {:line, Enum.random(@lines[id])}} | shown],
       %{quiet_until: now + @quiet_ms, decor: decor}}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp show(@sky, player, _unit, decor, _ctx),
    do: {[{:apply_aura, player.guid, @sky_change}], decor}

  defp show(@music, player, _unit, decor, _ctx),
    do: {[{:apply_aura, player.guid, @music_change}], decor}

  defp show(@decorator, _player, unit, before, ctx) do
    ctx
    |> Context.creatures(@decor_demo)
    |> Enum.filter(&(Context.distance(&1.position, unit.position) <= @demo_range))
    |> Enum.min_by(&Context.distance(&1.position, unit.position), fn -> nil end)
    |> case do
      nil ->
        {[], before}

      demo ->
        decor = Enum.random(Map.keys(@decor) -- [before])
        off = if before, do: [{:remove_aura, demo.guid, before, :any}], else: []

        {off ++ [{:apply_aura, demo.guid, decor}, {:keep_display, demo.guid, @decor[decor]}],
         decor}
    end
  end

  defp show(_architect, _player, _unit, decor, _ctx), do: {[], decor}
end
