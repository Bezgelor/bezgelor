defmodule BezgelorWorld.Scripts.WaterTempleDoor do
  @moduledoc """
  The Eldan Door on the bed of Lake Larallen (Creature2 31358, world 22), the way into the Water Temple of "Boon of
  Hydris" (Quest2 6785) and "The Sunken Temple" (6794); GitHub #3715.

  Nothing in the client's data opens it (no activate spell, no prerequisite), and the Rusty Frame (31371) round it is
  used by nobody: it is a scan target of the Scientist's "Forgotten Filtration" (mission 1693). Recordings of the live
  game show how it works:

    * a player with 6785 swims up to the shut door, and it opens by itself in half a second, with no prompt and no
      cast (youtube.com/watch?v=jI__2rhHVUw at 2:23:00, and sS__6KsjlCk at 0:52.9);
    * a player at arm's length from it, with neither quest to be seen, has it shut for eight seconds (gfuqSdXShMw at
      2:20). One who has done both quests and comes out on the way out's marker has it shut as well (jI__2rhHVUw at
      2:32:06), but stands farther from it than `reach/0`.

  So the door opens for who has something to do inside (`business?/2`), when they come within `reach/0`, and shuts once
  none of them is there. The portal behind it (`water-temple:in`, `Zone.TeleporterHooks`) carries nobody through the
  shut door (`open?/1`). `Zone.Creatures` spawns the door shut (`@scripted_doors`).

  The reach is measured from the recordings' frames (7 to 8 m). Designed (docs/design/designed-values.md, "The Water
  Temple's way in"): that the door is one for all: who swims in beside a player it opened for is carried too. No
  recording has a second player there. Logs `[WaterTemple]`.
  """
  @door 31_358
  @reach 8.0
  # The door's unit stands at the foot of its frame, the middle of the opening this much higher (the portal's prop).
  @middle 5.2

  use BezgelorWorld.Script, creature: [@door], range: @reach, range_height: @middle

  require Logger

  alias BezgelorCore.AI
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.Creatures

  @boon_of_hydris 6785
  @sunken_temple 6794
  # QuestStates Accepted, Achieved and Completed.
  @under_way_or_done [1, 2, 3]
  # QuestState Botched: 6794 out of time. Artemis Zin, in the temple, gives it again.
  @failed 4
  # How often the door looks again while somebody is near: a quest taken or handed in there counts too.
  @look_ms 500

  @doc "How near the middle of the opening a player opens the door (m)."
  def reach, do: @reach

  @doc "How often the door looks at who is near (ms)."
  def look_ms, do: @look_ms

  @doc """
  Has a player with these QuestStates of 6785 and 6794 (nil: not in the log) something to do in the temple? Either
  quest under way or to be handed in there; and, 6785 done, 6794, which only Artemis Zin in the temple gives and which
  asks for a higher level. With 6794 done, challenge 532 is still there (designed: no recording has such a player
  within reach). 6794 failed is had from her again.
  """
  @spec business?(non_neg_integer() | nil, non_neg_integer() | nil) :: boolean()
  def business?(boon, temple), do: boon in @under_way_or_done or temple in [@failed | @under_way_or_done]

  @doc "Does the door stand open in the zone of `state` (`Zone.Instance`)?"
  @spec open?(map()) :: boolean()
  def open?(%{zone_creatures: %{creatures: all} = creatures}) do
    creatures
    |> Creatures.units_by_creature()
    |> Map.get(@door, %{})
    |> Enum.any?(fn {guid, _} ->
      match?(%{door_open: true}, all[guid]) and not AI.dead?(all[guid].ai) and
        not Map.get(all[guid], :despawned, false)
    end)
  end

  @impl true
  def on_load(_ctx), do: {[], %{open?: false}}

  @impl true
  def on_enter_range(_player, ctx), do: look(ctx)

  @impl true
  def on_timer(:look, _data, ctx), do: look(ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  defp look(ctx) do
    near = Enum.filter(Context.players(ctx), &Context.in_range?(ctx, &1.guid))
    open? = Enum.any?(near, &something_to_do?(ctx, &1.guid))
    # (One timer of the name: an arrival starts it anew.)
    again = if near == [], do: [], else: [{:timer, :look, @look_ms}]
    {again ++ turn(Context.state(ctx).open?, open?), %{open?: open?}}
  end

  defp turn(same, same), do: []

  defp turn(_was, open?) do
    Logger.info("[WaterTemple] the door on the lake bed #{if open?, do: "opens", else: "shuts"}")
    [{:door, :self, if(open?, do: :open, else: :close)}]
  end

  defp something_to_do?(ctx, guid),
    do:
      business?(
        Context.quest_state(ctx, guid, @boon_of_hydris),
        Context.quest_state(ctx, guid, @sunken_temple)
      )
end
