defmodule Bezgelor.ChecksTest do
  @moduledoc "The hooks that answer yes or no, and the payloads of hook API 1.1."
  use ExUnit.Case, async: false

  @moduletag :capture_log

  alias Bezgelor.Hooks
  alias Bezgelor.Hooks.{MayEquip, PlayerDeath, RestAccrual, XpAward}

  defmodule Allows do
    def check(:may_equip, %MayEquip{}, _ctx), do: :ok
  end

  defmodule Refuses do
    def check(:may_equip, %MayEquip{item_id: id}, _ctx), do: {:deny, "not #{id}"}
  end

  defmodule RefusesToo do
    def check(:may_equip, _item, _ctx), do: {:deny, "the second"}
  end

  defmodule Raises do
    def check(:may_equip, _item, _ctx), do: raise("boom")
  end

  defmodule Exits do
    def check(:may_equip, _item, _ctx), do: exit(:nope)
  end

  defmodule SaysFalse do
    def check(:may_equip, _item, _ctx), do: false
  end

  defmodule NoText do
    def check(:may_equip, _item, _ctx), do: {:deny, :no_text}
  end

  defmodule BySetting do
    def check(:may_equip, %MayEquip{quality: quality}, %{settings: %{best: best}}),
      do: if(quality > best, do: {:deny, "too good"}, else: :ok)
  end

  setup do
    Hooks.put_table(%{})
    on_exit(fn -> Hooks.put_table(%{}) end)
  end

  @item %MayEquip{character_id: 1, item_id: 447, quality: 3}

  defp table(modules) do
    Hooks.put_table(%{{:check, :may_equip} => Enum.map(modules, &{&1, &1, 50})})
  end

  test "without a module the answer is :ok and the payload is not built" do
    refute Hooks.check?(:may_equip)
    assert :ok = Hooks.check(:may_equip, fn -> flunk("built for nobody") end)
  end

  test "the first refusal is the answer, and the payload is built once" do
    table([Allows, Refuses, RefusesToo])
    assert Hooks.check?(:may_equip)
    me = self()

    build = fn ->
      send(me, :built)
      @item
    end

    assert {:deny, "not 447"} = Hooks.check(:may_equip, build)
    assert_received :built
    refute_received :built
    assert {:deny, "not 447"} = Hooks.check(:may_equip, @item)
  end

  test "a check that breaks, or answers anything else, stops nobody" do
    for broken <- [Raises, Exits, SaysFalse, NoText] do
      table([broken])
      assert :ok = Hooks.check(:may_equip, @item), inspect(broken)
      table([broken, Refuses])
      assert {:deny, "not 447"} = Hooks.check(:may_equip, @item), inspect(broken)
    end
  end

  test "a check sees the module's settings" do
    on_exit(fn -> Hooks.put_settings(BySetting, %{}) end)
    table([BySetting])
    Hooks.put_settings(BySetting, %{best: 2})
    assert {:deny, "too good"} = Hooks.check(:may_equip, @item)
    Hooks.put_settings(BySetting, %{best: 3})
    assert :ok = Hooks.check(:may_equip, @item)
  end

  test "every check is timed" do
    me = self()
    handler = "checks-test-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:bezgelor, :module, :check],
      fn _event, measured, meta, _config -> send(me, {:timed, measured, meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    table([Allows])
    Hooks.check(:may_equip, @item)
    assert_received {:timed, %{duration: _}, %{module: Allows, ok?: true, denied?: false}}
    table([Refuses])
    Hooks.check(:may_equip, @item)
    assert_received {:timed, _, %{module: Refuses, ok?: true, denied?: true}}
    table([Raises])
    Hooks.check(:may_equip, @item)
    assert_received {:timed, _, %{module: Raises, ok?: false, denied?: false}}
  end

  describe "what core takes from a filter" do
    test "a death: the share and the message, nothing else" do
      before = %PlayerDeath{character_id: 1, level: 9, cause: :fall}
      changed = %{before | character_id: 2, level: 50, cause: :gm, xp_loss: 7, message: "Gone."}

      assert PlayerDeath.sanitize(changed, before) == %{
               before
               | xp_loss: 1.0,
                 message: "Gone."
             }

      assert PlayerDeath.sanitize(%{before | xp_loss: -1, message: ""}, before) == before
      assert PlayerDeath.sanitize(%{before | xp_loss: :all, message: 5}, before) == before
    end

    test "rested experience: a whole amount, never below nothing" do
      before = %RestAccrual{amount: 100, source: :offline, character_id: 1}

      assert RestAccrual.sanitize(%{before | amount: 49.6, source: :item}, before) ==
               %{before | amount: 50}

      assert RestAccrual.sanitize(%{before | amount: -5}, before).amount == 0
      assert RestAccrual.sanitize(%{before | amount: nil}, before).amount == 0
    end

    test "an award knows who is near only when it is asked" do
      assert XpAward.near(XpAward.new(10, 2)) == []
      assert XpAward.near(%{XpAward.new(10, 2) | near: fn -> [7, 8] end}) == [7, 8]
    end
  end
end
