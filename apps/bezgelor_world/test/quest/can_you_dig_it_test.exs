defmodule BezgelorWorld.Quest.CanYouDigItTest do
  @moduledoc """
  "Can You Dig It?" (challenge 508, Southtech Ledges; #4343): a clue that is dug up points to the treasure, and the
  treasure wins the challenge. Its area is no goal.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.CanYouDigIt
  alias BezgelorWorld.Zone.Instance

  @challenge 508
  @goal 33_474
  @clue 33_475
  @arrow 33_476
  # A captured clue, and the first place of the treasure.
  @clue_at {-2964.8, -720.2, -2455.8}
  @buried {-2971.08, -734.62, -2580.93}
  @ledges {-2934.2, -764.3, -2520.4}

  setup do
    id = 88_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 894_000 + System.unique_integer([:positive]),
        scripts: [{:map, [22], CanYouDigIt, nil}],
        load_timeout: 240_000
      )

    {:ok, id: id, zone: zone}
  end

  defp player(c, at),
    do:
      enter(c.zone, connection(), id: c.id, position: at, character: [level: 9, faction_id: 166])

  defp running?(c, guid),
    do:
      Map.has_key?(
        Instance.activity(c.zone, {:player_challenges, guid}).challenges.active,
        @challenge
      )

  defp treasure(c), do: for(t <- creatures_of(c.zone, @goal, @ledges, 250.0), do: t.entity)

  defp arrow(c),
    do:
      Enum.find_value(actions(c.zone), fn {_, act} ->
        with({:spawn, @arrow, _, opts} <- act, do: Map.new(opts), else: (_ -> nil))
      end)

  test "the treasure wins the challenge, and is buried somewhere else", c do
    assert [%{guid: first, position: at}] = treasure(c)
    guid = player(c, at)
    :ok = Instance.activity(c.zone, {:challenge, guid, :activate, @challenge, 1})
    Process.sleep(1_500)
    assert running?(c, guid), "the area is no goal"

    Instance.activate_unit(c.zone, guid, first)
    assert eventually(fn -> not running?(c, guid) end, 5_000)
    assert eventually(fn -> match?([%{guid: other}] when other != first, treasure(c)) end, 6_000)
    assert script_errors(c.zone) == []
  end

  test "a clue shows an arrow that points to the treasure", c do
    [%{entity: %{guid: clue, position: {x, _, z} = at}} | _] =
      creatures_of(c.zone, @clue, @clue_at, 2.0)

    guid = player(c, at)
    :ok = Instance.activity(c.zone, {:challenge, guid, :activate, @challenge, 1})
    Instance.activate_unit(c.zone, guid, clue)

    {gx, _, gz} = @buried
    assert eventually(fn -> is_map(arrow(c)) end, 5_000)
    assert_in_delta arrow(c).yaw, :math.atan2(x - gx, z - gz), 0.001
    assert running?(c, guid)
    assert script_errors(c.zone) == []
  end
end
