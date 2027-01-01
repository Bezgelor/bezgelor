defmodule BezgelorWorld.Zone.CreatureLinesTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position}, _ctx),
    do: [{:spawn, creature_id, position, tag: :speaker, level: 14, faction: 383}]
end

defmodule BezgelorWorld.Zone.CreatureLinesTest do
  @moduledoc """
  What a creature says when it is pulled, dies or kills (Creature2ActionText; GitHub #147, docs/design/creature-lines.md).

  The client says these lines itself. It picks one and rolls its chance on ServerUnitEnteredCombat, on
  ServerEntityDeathState and on a hit whose result says it killed. So the server sends each of the three once, and says
  none of these lines on top: "Ransacker" Rorgh (row 44, 100 % for all three) spoke twice.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.ServerMessages
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Zone.CreatureLinesTest.Spawner

  @rorgh 23_455
  @at {3.0, 0.0, 0.0}
  @sturdy 100_000_000

  # The scripted bosses' own Creature2ActionText rows: `{creatures, pull ++ death ++ kill}`.
  # Copied from the client's Creature2ActionText.tbl (build 16042; every text id of the row), each row by its boss's
  # Creature2 `creature2ActionTextId`. The extractor doesn't take that table, so there is nothing here to derive it from.
  @client_says [
    # 44, "Ransacker" Rorgh
    {[23_455], Enum.to_list(253_288..253_299)},
    # 736, Slavemaster Drokk
    {[32_536, 32_539],
     [441_405, 441_406, 441_334, 562_505, 562_506, 562_507, 441_335, 562_508, 562_509, 562_510]},
    # 737, Forgemaster Trogun
    {[32_531, 32_533],
     Enum.to_list(441_396..441_402) ++ [441_340, 441_341, 560_682, 560_683, 560_684]},
    # 1099, Security Chief Kondovich
    {[71_287, 71_288], Enum.to_list(706_591..706_599) ++ [706_792, 706_793, 706_794]},
    # 1103, the Insane Crew Chief
    {[71_467, 71_472],
     [
       719_005,
       719_006,
       719_007,
       719_013,
       719_028,
       719_029,
       719_030,
       719_031,
       719_033,
       719_034,
       719_035,
       719_037
     ]}
  ]

  defp spec(auto_attack) do
    [{Encounter, spec}] = Registry.lookup(:creature, @rorgh)

    %{
      spec
      | abilities: [],
        stationary: true,
        auto_attack: if(auto_attack, do: spec.auto_attack, else: false)
    }
  end

  defp rorgh(opts) do
    zone =
      start_zone(
        scripts: [
          {:map, :all, Spawner, nil},
          {:creature, [@rorgh], Encounter, spec(opts[:swings])}
        ]
      )

    player = enter(zone, connection(), health: Keyword.get(opts, :health, @sturdy), luck: false)
    Instance.scripts(zone, {:signal_maps, :spawn, {@rorgh, @at}})

    guid =
      eventually(
        fn ->
          with [c | _] <- creatures_of(zone, @rorgh, @at, 5.0),
               do: c.entity.guid,
               else: (_ -> nil)
        end,
        3_000
      )

    assert guid, "he did not spawn: #{inspect(script_errors(zone))}"
    await_packet(:server_entity_create)
    {zone, player, guid}
  end

  defp decoded(packets, op), do: for({^op, data} <- packets, do: ServerMessages.decode(op, data))

  defp said_by(packets, guid),
    do: Enum.filter(decoded(packets, :server_chat), &(&1.unit_id == guid))

  defp bubbles(packets), do: for({:server_story_text_unit, data} <- packets, do: data)

  test "the pull: the client is told once that he fights, and he says nothing on top" do
    {zone, player, guid} = rorgh(swings: false)
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    packets = collect_packets(1_000)

    assert [%{in_combat: true}] =
             Enum.filter(decoded(packets, :server_unit_entered_combat), &(&1.unit_id == guid))

    assert said_by(packets, guid) == []
    assert bubbles(packets) == []
    assert script_errors(zone) == []
  end

  test "his death: the client is told once that he died, and he says nothing on top" do
    {zone, player, guid} = rorgh(swings: false)
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    collect_packets(500)
    {:ok, :killed, _} = damage(zone, guid, player, 1_000_000_000)
    packets = collect_packets(1_000)

    assert [%{dead: true}] =
             Enum.filter(decoded(packets, :server_entity_death_state), &(&1.unit_id == guid))

    assert said_by(packets, guid) == []
    assert bubbles(packets) == []
  end

  test "he kills a player: the swing that does it says so" do
    {zone, player, guid} = rorgh(swings: true, health: 1)
    damage(zone, guid, player, 1)

    assert eventually(
             fn -> match?({:ok, %{health: 0}}, Instance.get_entity(zone, player)) end,
             20_000
           ),
           "he did not kill the player"

    packets = collect_packets(1_000)

    kills =
      for op <- [:server_spell_go, :server_spell_effect_result_announce],
          %{targets: targets} <- decoded(packets, op),
          %{unit_id: ^player, hits: hits} <- targets,
          %{killed: true} <- hits,
          do: op

    assert [_] = kills
    assert said_by(packets, guid) == []
  end

  # Who speaks in an instance document or a holdout record, and the texts of their own row.
  @also [
    # 809, Arsenax Severus of the Hycrest Insurrection's ambush
    {48_373, Enum.to_list(458_675..458_678)},
    # 237, Demetra of "The Lifeblood Pool"
    {33_061, [306_326, 306_327]},
    # 935 and 948, Rona and Novak of "Adventures in Archaeology"
    {56_309, [531_812, 531_813]},
    {57_049, [545_791, 611_427]}
  ]

  test "no instance document or holdout record has one of these lines said" do
    data = Application.app_dir(:bezgelor_data, "priv/data")

    files = [
      Path.join(data, "designed_quest_holdouts.json")
      | Path.wildcard(Path.join(data, "instances/*.json"))
    ]

    given = Enum.flat_map(files, &(&1 |> File.read!() |> Jason.decode!() |> lines()))
    assert length(given) > 100
    for {id, own} <- @also, do: assert(own -- (own -- given) == [], "creature #{id}")
  end

  # Every text id a document has somebody say.
  defp lines(%{} = map) do
    Enum.flat_map(map, fn {key, value} ->
      said = if key in ["line", "text_id", "say", "yell"], do: List.wrap(value), else: []
      Enum.filter(said, &is_integer/1) ++ lines(value)
    end)
  end

  defp lines(list) when is_list(list), do: Enum.flat_map(list, &lines/1)
  defp lines(_), do: []

  test "no scripted boss is given a line the client already says for it; the other lines stay" do
    for {creatures, own} <- @client_says, id <- creatures do
      assert [{Encounter, spec}] = Registry.lookup(:creature, id)
      twice = Enum.filter(text_ids(spec), &(&1 in own))
      assert twice == [], "creature #{id} says #{inspect(twice)} twice"
    end

    # Trogun's "The air becomes charged with exanite!" is no line of his row
    [{Encounter, trogun}] = Registry.lookup(:creature, 32_531)
    assert 470_862 in text_ids(trogun)
  end

  # Every text id anywhere in an encounter's spec.
  defp text_ids({:text_id, id}), do: [id]
  defp text_ids(%_{} = struct), do: struct |> Map.from_struct() |> text_ids()
  defp text_ids(%{} = map), do: map |> Map.values() |> text_ids()
  defp text_ids(list) when is_list(list), do: Enum.flat_map(list, &text_ids/1)
  defp text_ids(tuple) when is_tuple(tuple), do: tuple |> Tuple.to_list() |> text_ids()
  defp text_ids(_), do: []
end
