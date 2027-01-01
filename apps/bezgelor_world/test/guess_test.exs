defmodule BezgelorWorld.GuessTest do
  @moduledoc "`!progress` (`!guess` and `!wip` are silent aliases): how far along the place is, the labelled guesses of the target or the fight, the closing line (docs/design/player-commands.md)."
  use ExUnit.Case, async: true

  import BezgelorWorld.WhyFixtures, only: [snap: 1]

  alias BezgelorData.Guesses
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Guess
  alias BezgelorWorld.Guess.Chat

  @closing "Remember something different? /c remember <what you remember>"

  defp northern_wilds_zone do
    {id, _} =
      Guesses.all()["zones"]
      |> Enum.find(fn {_id, rated_id} ->
        BezgelorData.Names.name(:zone, rated_id) == "Northern Wilds"
      end)

    String.to_integer(id)
  end

  defp target(overrides),
    do:
      Map.merge(
        %{
          guid: 9,
          type: :creature,
          creature_id: 1,
          name: "Grunt",
          level: 5,
          faction: 0,
          dead?: false,
          distance: 3.0
        },
        overrides
      )

  test "an open-world zone: its level on the fidelity scale with the plain phrase" do
    # The zone's level moves with its evidence (tools/community/fidelity_map.py); the phrase follows it.
    {lines, meta} = Guess.lines(snap(%{zone_id: northern_wilds_zone()}))
    assert meta.scope == :zone and meta.level in ~w(0 0+ 1 1+ 2 2+ 3)
    assert hd(lines) == "You are in Northern Wilds: #{Guesses.level_meaning(meta.level, :zone)}."
    assert List.last(lines) == @closing
  end

  test "an instance: the instance's level, not the zone's" do
    {lines, meta} = Guess.lines(snap(%{world_id: 382, zone_id: 271}))

    assert hd(lines) ==
             "You are in Stormtalon's Lair: tuned against recorded fights and the guides' numbers."

    assert meta.scope == :instance and meta.level == "3"
  end

  test "a range level takes the phrase of its first value" do
    assert Guess.level_phrase("1 to 2") == Guess.level_phrase("1")
  end

  test "every fidelity value has its plain phrase, by zone or instance; an unknown one falls back to the raw label" do
    assert Guess.level_phrase("0") == "not built yet: no creatures are placed here"

    assert Guess.level_phrase("1") ==
             "our test characters have played its quests through to the end"

    assert Guess.level_phrase("2") =~ "every one of its quests to the end"
    assert Guess.level_phrase("1", :instance) =~ "playable from start to finish"
    assert Guess.level_phrase("2", :instance) =~ "every mechanic we could document"

    for level <- ~w(0 0+ 1 1+ 2 2+ 3), scope <- [:zone, :instance] do
      assert Guess.level_phrase(level, scope) == Guesses.level_meaning(level, scope)
    end

    assert Guess.level_phrase("9") == "9"
    assert Guess.level_phrase("not a level") == "not a level"
  end

  test "!progress, !guess and !wip all answer" do
    session = %{character_id: 1}
    snapshot = snap(%{zone_id: northern_wilds_zone()})

    answers =
      for verb <- ~w(progress guess wip), do: Chat.run(verb, session, snapshot: {:ok, snapshot})

    assert length(Enum.uniq(answers)) == 1
    assert hd(answers) |> hd() =~ "You are in Northern Wilds"
  end

  test "the chat handler dispatches progress, guess and wip, naming !progress" do
    state = %{session_data: %{character_id: 1}}

    for verb <- ~w(progress guess wip) do
      {[{:server_chat, payload}], _state} =
        BezgelorWorld.Handler.ClientChatHandler.command(verb, state)

      assert system_text(payload) == "You can only use /c progress in the world."
    end
  end

  test "the chat handler's !help names !progress, never !guess or !wip" do
    {[{:server_chat, payload}], _state} =
      BezgelorWorld.Handler.ClientChatHandler.command("help", %{session_data: %{character_id: 1}})

    help = system_text(payload)
    assert help =~ "/c progress"
    refute help =~ "/c guess"
    refute help =~ "/c wip"
  end

  # A player reports that /c is the shout in the French client (#2330): !help is what such a player can type.
  test "the chat handler's !help names ! and /cc for a language that uses /c itself" do
    {[{:server_chat, payload}], _state} =
      BezgelorWorld.Handler.ClientChatHandler.command("help", %{session_data: %{character_id: 1}})

    help = system_text(payload)
    assert help =~ "/cc stuck"
    assert help =~ "!stuck"
  end

  # The text of a System-channel ServerChat, up to and including the wide string.
  defp system_text(payload) do
    {:ok, 2, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
    {:ok, _chat_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _flags, r} = PacketReader.read_bits(r, 3)
    {:ok, _from_realm_id, r} = PacketReader.read_bits(r, 14)
    {:ok, _from_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _from_name, r} = PacketReader.read_wide_string(r)
    {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _r} = PacketReader.read_wide_string(r)
    text
  end

  test "an unrated place says so" do
    {lines, meta} = Guess.lines(snap(%{world_id: 424_242, zone_id: 424_242}))
    assert hd(lines) =~ "not rated this place yet"
    assert meta.scope == :none and meta.level == nil
  end

  test "a boss as target: a few of its labelled guesses and how many more" do
    {lines, meta} =
      Guess.lines(
        snap(%{
          world_id: 382,
          zone_id: 271,
          target: target(%{creature_id: 17_160, name: "Blade-Wind the Invoker"})
        })
      )

    text = Enum.join(lines, "\n")
    assert text =~ "Blade-Wind the Invoker (your target):"
    assert text =~ "we guessed"
    assert Enum.count(lines, &String.starts_with?(&1, "- ")) in 1..4
    assert meta.guesses in 1..3
    assert length(lines) <= 8
    assert List.last(lines) == @closing
  end

  test "in an encounter with nothing targeted: the boss of the fight" do
    {lines, _} = Guess.lines(snap(%{world_id: 382, zone_id: 271, encounter_creature_id: 17_160}))
    assert Enum.join(lines, "\n") =~ "(the fight you are in)"
  end

  test "a creature the data has no guesses about: says so" do
    {lines, meta} =
      Guess.lines(
        snap(%{zone_id: northern_wilds_zone(), target: target(%{creature_id: 1, name: "Grunt"})})
      )

    assert Enum.join(lines, "\n") =~ "Grunt (your target): nothing about it is marked as a guess."
    assert meta.guesses == 0
  end

  test "an open-world creature with a guessed drop pool: at least one guess line" do
    # Snowstep Stag, a Whitevale beast with a family drop pool and no instance of its own
    {lines, meta} =
      Guess.lines(
        snap(%{
          zone_id: northern_wilds_zone(),
          target: target(%{creature_id: 15_382, name: "Snowstep Stag"})
        })
      )

    text = Enum.join(lines, "\n")
    assert text =~ "Snowstep Stag (your target):"
    assert text =~ "drops"
    # the drop pool shares the top-level basis, which the loader fills in
    assert text =~ "designed"
    assert meta.guesses >= 1
    assert List.last(lines) == @closing
  end

  test "an open-world creature with no model: the designed humanoid drop pool" do
    # Augmented Prisoner, model_info_id 0 in Algoroc
    {lines, meta} =
      Guess.lines(
        snap(%{
          zone_id: northern_wilds_zone(),
          target: target(%{creature_id: 35_131, name: "Augmented Prisoner"})
        })
      )

    text = Enum.join(lines, "\n")
    assert text =~ "Augmented Prisoner (your target):"
    assert text =~ "drops"
    assert meta.guesses >= 1
  end

  test "no target: tells the player to target a boss" do
    {lines, _} = Guess.lines(snap(%{zone_id: northern_wilds_zone()}))
    assert Enum.join(lines, "\n") =~ "Target a boss or a creature"
  end

  test "a vendor whose stock is our own choice" do
    id = hd(Guesses.all()["vendors_guessed"])

    {lines, _} =
      Guess.lines(
        snap(%{
          zone_id: northern_wilds_zone(),
          target: target(%{creature_id: id, name: "Merchant"})
        })
      )

    assert Enum.join(lines, "\n") =~ "our own choice"
  end

  test "another player as target is not described" do
    {lines, _} =
      Guess.lines(
        snap(%{
          zone_id: northern_wilds_zone(),
          target: target(%{type: :player, creature_id: nil})
        })
      )

    refute Enum.join(lines, "\n") =~ "your target"
  end

  test "help names only !progress" do
    help = Enum.join(Guess.help(), " ")
    assert help =~ "/c progress"
    refute help =~ "/c guess"
    refute help =~ "/c wip"
    assert help =~ "/c remember"
  end
end
