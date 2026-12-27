-- Runs the recorder's bulk reads (id scans, window reads) a little at a time so no frame is slowed down. The pattern
-- is the main addon's map sampler: a time budget per frame measured with debugprofilestop() differences (the call
-- that resets the clock is never used: it would disturb other addons' profiling), and a fixed step count when there
-- is no clock.
-- One hidden frame; its OnUpdate script is set only while a job is waiting. Nothing runs during combat lockdown.
local _, ns = ...

local Scheduler = {}
ns.Scheduler = Scheduler

Scheduler.FRAME_BUDGET_MS = 2
Scheduler.FALLBACK_STEPS = 4

local queue = {} -- { name, step, onError } in running order
local frame

local function clock()
    if type(debugprofilestop) ~= "function" then
        return nil
    end
    local now = debugprofilestop()
    return type(now) == "number" and now or nil
end

local function setUpdating(active)
    if frame then
        frame:SetScript("OnUpdate", active and Scheduler.run or nil)
    end
end

local function isPending(name)
    for _, job in ipairs(queue) do
        if job.name == name then
            return true
        end
    end
    return false
end

--- Queues a job. `step()` does a little work and returns true when the job is done. A name that is already pending
--- is ignored (this debounces repeated events); `front` puts the job at the head of the queue. When `step` raises,
--- the job is dropped, `onError(err)` is called, and the next job runs.
function Scheduler.add(name, step, onError, front)
    if isPending(name) then
        return false
    end
    if not frame then
        frame = CreateFrame("Frame")
    end
    local job = { name = name, step = step, onError = onError }
    if front then
        table.insert(queue, 1, job)
    else
        queue[#queue + 1] = job
    end
    setUpdating(true)
    return true
end

local function runStep(job)
    local ok, result = pcall(job.step)
    if ok and result ~= true then
        return
    end
    for index, queued in ipairs(queue) do
        if queued == job then
            table.remove(queue, index)
            break
        end
    end
    if not ok and job.onError then
        pcall(job.onError, result)
    end
end

--- Runs steps of the queued jobs: at least one, then until the frame budget is spent (FALLBACK_STEPS steps without
--- a clock). Does nothing in combat.
function Scheduler.run()
    if ns.tryCall(InCombatLockdown) == true then
        return
    end
    local started, steps = clock(), 0
    while queue[1] do
        runStep(queue[1])
        steps = steps + 1
        local now = started and clock()
        if now then
            if now - started >= Scheduler.FRAME_BUDGET_MS then
                break
            end
        elseif steps >= Scheduler.FALLBACK_STEPS then
            break
        end
    end
    if not queue[1] then
        setUpdating(false)
    end
end

--- Names of the jobs that are waiting, in running order.
function Scheduler.pending()
    local names = {}
    for _, job in ipairs(queue) do
        names[#names + 1] = job.name
    end
    return names
end

--- The hidden frame, once a job was added (for specs).
function Scheduler.frame()
    return frame
end
