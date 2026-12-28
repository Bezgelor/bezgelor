defmodule BezgelorWorld.GmGuardTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorWorld.GmGuard

  describe "check/3" do
    test "prod with the switch on refuses and names the setting and the way out" do
      assert {:error, msg} = GmGuard.check(:prod, true, false)
      assert msg =~ "gm_commands_for_all"
      assert msg =~ "BEZGELOR_ALLOW_GM_FOR_ALL"
    end

    test "prod with the switch and the escape hatch warns" do
      assert {:warn, msg} = GmGuard.check(:prod, true, true)
      assert msg =~ "BEZGELOR_ALLOW_GM_FOR_ALL"
    end

    test "dev warns that it is the development setup, test and a switch that is off say nothing" do
      assert {:warn, msg} = GmGuard.check(:dev, true, false)
      assert msg =~ "development setup only"
      assert :ok = GmGuard.check(:test, true, false)
      assert :ok = GmGuard.check(:prod, false, false)
    end
  end

  describe "enforce!/0" do
    setup do
      saved = for k <- [:config_env, :gm_commands_for_all], do: {k, Application.get_env(:bezgelor_world, k)}
      old_var = System.get_env("BEZGELOR_ALLOW_GM_FOR_ALL")
      System.delete_env("BEZGELOR_ALLOW_GM_FOR_ALL")

      on_exit(fn ->
        for {k, v} <- saved do
          if v == nil,
            do: Application.delete_env(:bezgelor_world, k),
            else: Application.put_env(:bezgelor_world, k, v)
        end

        if old_var,
          do: System.put_env("BEZGELOR_ALLOW_GM_FOR_ALL", old_var),
          else: System.delete_env("BEZGELOR_ALLOW_GM_FOR_ALL")
      end)
    end

    test "prod refuses, then starts with the escape hatch and logs a warning" do
      Application.put_env(:bezgelor_world, :config_env, :prod)
      Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

      assert_raise RuntimeError, ~r/gm_commands_for_all/, fn -> GmGuard.enforce!() end

      System.put_env("BEZGELOR_ALLOW_GM_FOR_ALL", "1")
      log = capture_log([level: :warning], fn -> assert :ok = GmGuard.enforce!() end)
      assert log =~ "every account can run every admin command"
    end

    test "dev starts, as before, and logs one warning" do
      Application.put_env(:bezgelor_world, :config_env, :dev)
      Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

      # The guard logs in the caller. Other processes can warn during the same capture.
      log =
        [level: :warning, metadata: [:pid], format: "\x1e$metadata[$level] $message"]
        |> capture_log(fn -> assert :ok = GmGuard.enforce!() end)
        |> String.split("\x1e", trim: true)
        |> Enum.filter(&String.starts_with?(&1, "pid=#{:erlang.pid_to_list(self())} "))
        |> Enum.join("\n")

      assert log =~ "gm_commands_for_all is on"
      assert length(Regex.scan(~r/\[warning\]/, log)) == 1
    end
  end
end
