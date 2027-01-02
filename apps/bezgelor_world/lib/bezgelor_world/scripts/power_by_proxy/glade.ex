defmodule BezgelorWorld.Scripts.PowerByProxy.Glade do
  @moduledoc """
  The glade of "Power by Proxy" (WorldZone 2898): the event's objectives

    * 2223 "Meet with Drusera": a player comes near her;
    * 2268 "Listen to Drusera": three lines;
    * 2267 "Watch Drusera grow a tree": her cast 63248 at an unseen target behind her, where a tree then stands;
    * 2275 "Gain Genesis Prime powers from Drusera": a talk with her (type 17, the event's own credit);
    * 2226 "Use Drusera's power to grow trees from seed pods" (3) and 2273 "... to make plants grow" (5), in any
      order: Grow Plants (57636) cast at a Seed Pod (53419) or a Flower Seedling (53519).

  The units, spells and lines are the client's; the recordings give the pauses to a second or two, where one was
  made out. The rest is ours and in docs/design/designed-values.md, "Power by Proxy".
  """

  alias BezgelorWorld.Script.Context

  import BezgelorWorld.Scripts.PowerByProxy,
    only: [advance: 1, line: 2, message: 2, open?: 2, spent: 2]

  @meet 2223
  @listen 2268
  @watch 2267
  @learn 2275
  @trees 2226
  @plants 2273

  @drusera 53_461
  @seed_pod 53_419
  @seedling 53_519
  @tree 53_409
  @unseen_target 53_475

  # W2967 - Grow Trees and Plants Action Bar - DruseraGivesPower, and its button, "Grow Plants".
  @gift 57_620
  @power 57_636
  # Drusera Blast - w2967 - Intro - Flavor (2 s cast).
  @her_cast 63_248

  # -- what is ours, in one place ------------------------------------------------------------------

  # Where she is met (WorldLocation2 42025) and how near.
  @drusera_place {229.34, -934.51, 78.89}
  @meet_m 9.0
  # Her tree: 10 m behind her.
  @her_tree {223.0, -932.69, 70.0}
  # A tree is drawn at half its model's size: modelScale 0.05 times the 10 of its Scale Up spell (57634).
  @tree_scale 10.0
  # From the recordings, to a second: she is listened to for 10 s and watched for 5; a plant stands 2 s after the
  # cast and counts 2.7 s later.
  @second_line_ms 3_000
  @third_line_ms 6_500
  @listen_ms 10_000
  @her_tree_ms 2_500
  @watch_ms 5_500
  @grown_ms 2_000
  @counted_ms 2_700

  # -- lines (LocalizedText) and communicator messages ----------------------------------------------

  # "I've been waiting for you."
  @welcome 505_592
  # "I'm so glad you could make it ...", "The Eldan were trying to prove ..."
  @glad 500_665
  @masters 518_002
  # "I can raise mountains ... Let me show you what I mean."
  @show 500_687
  # "Let me give you some of my powers ...", "Find some seed pods and young plants ..."
  @offer 519_088
  @find 519_091
  # With the first tree and the second.
  @tree_messages %{1 => 6727, 2 => 6728}

  # StandState State1: the grown look of the seedling's model.
  @grown_look 4

  def drusera, do: @drusera
  def gift, do: @gift
  def power, do: @power

  @doc "Is there something to grow (the power's bar is up)?"
  def growing?(state), do: open?(state, @trees) or open?(state, @plants)

  @doc "A step of the event opened, counted or closed."
  def step(@meet, :succeeded, _count), do: [line(@welcome, 0)]

  def step(@listen, :active, 0) do
    [
      line(@glad, @second_line_ms),
      line(@masters, @third_line_ms),
      {:timer, {:advance, @listen}, @listen_ms}
    ]
  end

  def step(@watch, :active, 0) do
    [
      line(@show, 0),
      {:spawn, @unseen_target, @her_tree, tag: :her_target},
      {:cast, {:creature_id, @drusera}, @her_cast, {:spawned, :her_target}},
      {:timer, {:glade, :her_tree}, @her_tree_ms},
      {:timer, {:advance, @watch}, @watch_ms}
    ]
  end

  def step(@learn, :active, 0), do: [line(@offer, 0)]
  def step(@learn, :succeeded, _count), do: [line(@find, 1_500)]

  def step(@trees, :active, count) when is_map_key(@tree_messages, count),
    do: [message(@tree_messages[count], 0)]

  def step(_id, _status, _count), do: []

  @doc "Drusera is met by the first player near her."
  def check(players, state) do
    if open?(state, @meet) and
         Enum.any?(players, &(Context.distance(&1.position, @drusera_place) <= @meet_m)),
       do: [advance(@meet)],
       else: []
  end

  @doc """
  Grow Plants was cast: one pod or seedling of those the cast took grows, once. A tree after the third and
  a plant after the fifth still grow, and count nothing.
  """
  def cast(%{targets: targets}, state, ctx) do
    found =
      Enum.find(targets, fn guid ->
        guid not in state.grown and
          match?(
            %{creature_id: id} when id in [@seed_pod, @seedling],
            Context.creature(ctx, guid)
          )
      end)

    if found && growing?(state),
      do:
        {[{:timer, {:glade, {:grown, found}}, @grown_ms}],
         %{state | grown: MapSet.put(state.grown, found)}},
      else: :ok
  end

  @doc false
  def timer(:her_tree, _data, _ctx),
    do: [
      {:despawn, {:spawned, :her_target}},
      {:spawn, @tree, @her_tree, scale: @tree_scale, tag: :trees}
    ]

  def timer({:grown, guid}, _data, ctx) do
    case Context.creature(ctx, guid) do
      %{creature_id: @seed_pod, position: at, rotation: {yaw, _, _}} ->
        [
          {:despawn, guid},
          {:spawn, @tree, at, scale: @tree_scale, yaw: yaw, tag: :trees},
          {:timer, {:glade, {:counted, guid}}, @counted_ms, @trees}
        ]

      %{creature_id: @seedling} ->
        [
          {:keep_stand_state, guid, @grown_look},
          spent(@plants, guid),
          {:timer, {:glade, {:counted, guid}}, @counted_ms, @plants}
        ]

      _ ->
        :ok
    end
  end

  def timer({:counted, _guid}, objective, _ctx), do: [advance(objective)]
  def timer(_name, _data, _ctx), do: :ok
end
