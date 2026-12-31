defmodule BezgelorWorld.Scripts.FrostMelter do
  @moduledoc """
  The Aurin Frost Melter of "Thawing Out the Wildlife" (Quest2 5061, Whitevale; GitHub #1236): what Spell4 28356 does to
  the frozen animal it is cast at. Its one row is a RavelSignal to retail's script; the ice is a spell the animal is
  created in (`BezgelorProtocol.StandingSpells`).

  A recording of the live game shows seven thaws (https://www.youtube.com/watch?v=t2PDOLE3u0E&t=1130). As the cast ends
  the step counts, the ice goes, a small panel says what comes (three texts, LocalizedText 175184 to 175186, that no
  StoryPanel row has; the client writes it in the chat too), and the animal

    * dies of it (three), with no experience and no loot for the player;
    * attacks (two): it turns hostile 0.7 s later and is an ordinary foe, with experience and loot;
    * runs for its life (two).

  One that dies or runs does so for the player who thawed it alone (`{:spent, ...}`, `Zone.Thaw`). A fight is everybody's:
  an animal that attacks is out of its ice for all until its next life. Chosen values:
  docs/design/designed-values.md, "What the Aurin Frost Melter does".
  """
  use BezgelorWorld.Script, spell: 28_356, turns: [19_950, 19_968, 19_969, 19_970]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Quest.Abilities
  alias BezgelorWorld.Script.Context

  # Warm-Weather Jabbit, Pumera, Girrok, Razortail.
  @animals [19_950, 19_968, 19_969, 19_970]

  @outcomes [:dies, :attacks, :runs]
  @panels %{dies: 175_184, attacks: 175_185, runs: 175_186}
  @panel_ms 5_000

  @turns_ms 700
  # How often a foe whose fight may be over is looked at.
  @calm_ms 5_000

  @doc "What a thawed animal does: one of the three, equally likely; a binding's `%{outcome: x}` names it (the tests)."
  @spec outcome(term()) :: :dies | :attacks | :runs
  def outcome(%{outcome: outcome}) when outcome in @outcomes, do: outcome
  def outcome(_args), do: Enum.random(@outcomes)

  @impl true
  def on_cast(player, spell4_id, targets, ctx) do
    with true <- counts?(ctx, player, spell4_id),
         unit when is_integer(unit) <- Enum.find(targets, &animal?(ctx, &1)) do
      # (a cast begun before another player's thaw set it on them counts too, and the animal goes on with its fight)
      if frozen?(ctx, unit),
        do: thaw(player, unit, outcome(Context.args(ctx))),
        else: [{:use_unit, player, unit}]
    else
      _ -> :ok
    end
  end

  defp thaw(player, unit, outcome) do
    panel = ServerStoryPanelCustomShow.new(:default, @panels[outcome], duration_ms: @panel_ms)
    [{:packet, player, panel} | scene(outcome, player, unit)]
  end

  defp scene(:dies, player, unit), do: [{:use_unit, player, unit}, {:spent, player, unit, :dies}]
  defp scene(:runs, player, unit), do: [{:use_unit, player, unit}, {:spent, player, unit}]

  defp scene(:attacks, player, unit),
    do: [{:thaw, unit}, {:use_unit, player, unit}, {:timer, {:turn, unit}, @turns_ms, player}]

  @impl true
  def on_timer({:turn, unit}, player, _ctx),
    do: [{:turn_foes, unit, player}, {:timer, {:calm, unit}, @calm_ms}]

  # A foe nobody fights any more goes, or it would stand there hostile and without its ice.
  def on_timer({:calm, unit}, _data, ctx) do
    case Context.creature(ctx, unit) do
      %{alive?: true, thawed?: true, in_combat?: true} -> [{:timer, {:calm, unit}, @calm_ms}]
      %{alive?: true, thawed?: true} -> [{:leave, unit}]
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Is the step the melter is for still open for the player as the cast ends?
  defp counts?(ctx, player, spell4_id) do
    case Context.quest_log(ctx, player) do
      nil -> false
      log -> Enum.any?(Abilities.wanted(log), &match?({^spell4_id, _objective}, &1))
    end
  end

  defp animal?(ctx, unit),
    do: match?(%{creature_id: id} when id in @animals, Context.creature(ctx, unit))

  defp frozen?(ctx, unit),
    do: match?(%{alive?: true, thawed?: false}, Context.creature(ctx, unit))
end
