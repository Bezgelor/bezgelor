defmodule BezgelorWorld.LiveEvents.MallRunEndZoneTest do
  @moduledoc """
  Papa Phineas's closing line in a real zone (`ProtostarWinterfestMapScript`): when the SuperMall run
  completes, every player still in event 679 gets the communicator message for 638728. A player who
  joined late and is still in the run hears it; a player who left before the end hears nothing.
  """
  use BezgelorWorld.ScriptCase, async: false

  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @event 679
  @main 4577
  @greeter 4388
  @greeter_marker 49_197

  # Ends the run for the test: activates the Main Event and succeeds it (the run then completes).
  defmodule Finish do
    @moduledoc false
    use BezgelorWorld.Script, map: 3094

    @impl true
    def on_signal(:finish, {event, objective}, _ctx),
      do: [
        {:public_event, :activate, event, objective},
        {:public_event, :succeed, event, objective}
      ]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_302,
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], Finish, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  # A connection whose packets arrive tagged with its label, so two players can be told apart.
  defp listener(label) do
    test = self()
    relay = spawn_link(fn -> relay(test, label) end)
    {connection(relay), label}
  end

  defp relay(test, label) do
    receive do
      {:sent, opcode, data, _verdict} ->
        send(test, {:heard, label, opcode, data})
        relay(test, label)
    end
  end

  # The closing line is a story text (text 638728, from the announcer 68307): one packet per player.
  # The story-text packet is text id (32 bits), a random word (32), a flag byte (8) and the speaker
  # creature (18), as the doorbuster test reads it.
  defp closing_heard(label, ms \\ 1_500) do
    heard = receive_heard(label, ms)

    count =
      Enum.count(heard, fn
        {:server_story_text_communicator, data} -> closing?(data)
        _ -> false
      end)

    {count, "heard #{inspect(Enum.map(heard, &elem(&1, 0)))}"}
  end

  defp closing?(data) do
    {:ok, text, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _random, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 8)
    {:ok, speaker, _} = PacketReader.read_bits(r, 18)
    text == 638_728 and speaker == 68_307
  end

  defp receive_heard(label, ms) do
    receive do
      {:heard, ^label, opcode, data} -> [{opcode, data} | receive_heard(label, ms)]
    after
      ms -> []
    end
  end

  test "a completed run: the late joiner still in it hears the closing line, the player who left does not" do
    zone = zone()
    {conn_a, a_label} = listener(:a)
    {conn_b, b_label} = listener(:b)

    a = enter(zone, conn_a, position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, running_greeter(zone)) end, 5_000)

    # Player A leaves before the end; player B joins late and stays in the run.
    b = enter(zone, conn_b, position: wl(47_085), character: [level: 20], id: 2)
    move(zone, b, wl(@greeter_marker))
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, a)
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{id: @event}, running(zone)) end, 5_000)

    trigger(zone, "Finish", :on_signal, [:finish, {@event, @main}])

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run did not complete: #{inspect(running(zone))}")

    {heard_b, why_b} = closing_heard(b_label)
    assert heard_b == 1, "the late joiner: #{why_b}"
    {heard_a, why_a} = closing_heard(a_label, 300)
    assert heard_a == 0, "the player who left: #{why_a}"
    assert script_errors(zone) == []
  end

  defp running_greeter(zone) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == @greeter))
    end
  end
end
