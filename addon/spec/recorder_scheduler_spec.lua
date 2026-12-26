local Env = require("helpers.addon_env")

describe("Recorder scheduler", function()
    local ns, game, Scheduler

    -- a job that counts its steps and ends after `steps` of them
    local function counting(steps, log, tag)
        local done = 0
        return function()
            done = done + 1
            log[#log + 1] = tag
            return done >= steps
        end
    end

    before_each(function()
        ns, game = Env.startRecorder()
        Scheduler = ns.Scheduler
    end)

    it("spends at most the frame budget: two steps at 1 ms per clock call", function()
        local log = {}
        game.clockStepMs = 1
        Scheduler.add("job", counting(10, log, "a"))
        Scheduler.run()
        assert.equals(2, #log)
        Scheduler.run()
        assert.equals(4, #log)
    end)

    it("always runs at least one step, even when the first step spends the whole budget", function()
        local log = {}
        game.clockStepMs = 50
        Scheduler.add("job", counting(10, log, "a"))
        Scheduler.run()
        assert.equals(1, #log)
    end)

    it("runs FALLBACK_STEPS steps per frame without a clock", function()
        local log = {}
        _G.debugprofilestop = nil
        Scheduler.add("job", counting(10, log, "a"))
        Scheduler.run()
        assert.equals(4, #log)
        _G.debugprofilestop = function() return "no number" end
        Scheduler.run()
        assert.equals(8, #log)
    end)

    it("does nothing in combat and goes on afterwards", function()
        local log = {}
        Scheduler.add("job", counting(2, log, "a"))
        game.inCombat = true
        Scheduler.run()
        assert.same({}, log)
        assert.same({ "job" }, Scheduler.pending())
        game.inCombat = false
        game.flush()
        assert.equals(2, #log)
    end)

    it("drops only the job that raises, tells its error handler, and runs the next job", function()
        local log, failure = {}, nil
        Scheduler.add("broken", function() error("boom") end, function(err) failure = err end)
        Scheduler.add("fine", counting(1, log, "fine"))
        game.flush()
        assert.matches("boom", failure)
        assert.same({ "fine" }, log)
        assert.same({}, Scheduler.pending())
    end)

    it("survives an error handler that raises too", function()
        local log = {}
        Scheduler.add("broken", function() error("boom") end, function() error("worse") end)
        Scheduler.add("fine", counting(1, log, "fine"))
        game.flush()
        assert.same({ "fine" }, log)
    end)

    it("ignores a job whose name is already pending, so repeated events debounce", function()
        local log = {}
        assert.is_true(Scheduler.add("job", counting(1, log, "first")))
        assert.is_false(Scheduler.add("job", counting(1, log, "second")))
        game.flush()
        assert.same({ "first" }, log)
        assert.is_true(Scheduler.add("job", counting(1, log, "third")))
        game.flush()
        assert.same({ "first", "third" }, log)
    end)

    it("puts a front job ahead of the queue", function()
        local log = {}
        Scheduler.add("one", counting(1, log, "one"))
        Scheduler.add("two", counting(1, log, "two"))
        Scheduler.add("window", counting(1, log, "window"), nil, true)
        assert.same({ "window", "one", "two" }, Scheduler.pending())
        game.flush()
        assert.same({ "window", "one", "two" }, log)
    end)

    it("sets OnUpdate only while jobs wait and clears it when the queue is empty", function()
        local log = {}
        assert.is_nil(Scheduler.frame())
        Scheduler.add("job", counting(2, log, "a"))
        local frame = Scheduler.frame()
        assert.is_function(frame.scripts.OnUpdate)
        game.clockStepMs = 100
        Scheduler.run()
        assert.is_function(frame.scripts.OnUpdate)
        Scheduler.run()
        assert.is_nil(frame.scripts.OnUpdate)
        Scheduler.add("again", counting(1, log, "b"))
        assert.is_function(frame.scripts.OnUpdate)
    end)

    it("runs its OnUpdate script through the frame", function()
        local log = {}
        Scheduler.add("job", counting(1, log, "a"))
        local frame = Scheduler.frame()
        frame.scripts.OnUpdate(frame, 0.016)
        assert.same({ "a" }, log)
    end)

    it("never shows its frame", function()
        Scheduler.add("job", function() return true end)
        assert.is_false(Scheduler.frame().shown)
    end)
end)
