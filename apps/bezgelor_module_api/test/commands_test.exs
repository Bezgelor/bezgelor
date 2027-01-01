defmodule Bezgelor.Hooks.CommandsTest do
  @moduledoc "A module's chat commands, as the game runs them (`Bezgelor.Hooks.command/3`)."
  use ExUnit.Case, async: false

  @moduletag :capture_log

  alias Bezgelor.Hooks
  alias Bezgelor.Module.Caller

  defmodule Greeter do
    def command("greet", args, caller), do: ["Hello, #{caller.name}.", Enum.join(args, "+")]
  end

  defmodule Broken do
    def command("raise", _args, _caller), do: raise("boom")
    def command("wrong", _args, _caller), do: "a text, not a list of texts"
  end

  setup do
    on_exit(fn -> Hooks.put_table(%{}) end)

    Hooks.put_table(%{
      {:command, "greet"} => [{Greeter, :greeter, "Says hello."}],
      {:command, "raise"} => [{Broken, :broken, "Breaks."}],
      {:command, "wrong"} => [{Broken, :broken, "Breaks."}]
    })

    {:ok, caller: %Caller{character_id: 1, name: "Example"}}
  end

  test "a word runs its module's command with the words after it", %{caller: caller} do
    assert Hooks.command?("greet")

    assert Hooks.command("greet", ["a", "b"], caller) == {:ok, ["Hello, Example.", "a+b"]}
  end

  test "a word no module has is nobody's", %{caller: caller} do
    refute Hooks.command?("other")
    assert Hooks.command("other", [], caller) == :none
  end

  test "a command that breaks says so to the player", %{caller: caller} do
    for word <- ["raise", "wrong"] do
      assert Hooks.command(word, [], caller) ==
               {:ok, ["/c #{word} did not work. Please try again later."]}
    end
  end

  test "the commands are listed by word" do
    assert [{"greet", "Says hello."}, {"raise", _}, {"wrong", _}] = Hooks.commands()
    Hooks.put_table(%{})
    assert Hooks.commands() == []
  end

  describe "the caller" do
    test "says what is worn only when asked, and nothing when core cannot say" do
      assert Caller.worn(%Caller{character_id: 1}) == []

      assert Caller.worn(%Caller{character_id: 1, worn: fn -> [%{item_id: 5}] end}) == [
               %{item_id: 5}
             ]
    end

    test "has no permission unless core says so" do
      refute Caller.can?(%Caller{character_id: 1}, "characters.revive")
      caller = %Caller{character_id: 1, can?: &(&1 == "characters.revive")}
      assert Caller.can?(caller, "characters.revive")
      refute Caller.can?(caller, "characters.kill")
    end
  end
end
