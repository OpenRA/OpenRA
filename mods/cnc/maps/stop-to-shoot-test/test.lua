Patrol = function()
	if PatrolTarget.IsDead then
		return
	end

	PatrolTarget.Move(PatrolSouth.Location)
	PatrolTarget.Wait(25)
	PatrolTarget.Move(PatrolNorth.Location)
	PatrolTarget.Wait(25)
	PatrolTarget.CallFunc(Patrol)
end

WorldLoaded = function()
	Patrol()
end
