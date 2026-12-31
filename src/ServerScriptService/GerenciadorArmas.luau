-- ============================================================
-- MODULE: GerenciadorArmas
-- TIPO: ModuleScript
-- LOCAL: ServerScriptService
--
-- O QUE FAZ:
-- Spawna armas aleatoriamente no labirinto antes de cada onda
-- de perseguidores. Controla quem pegou a arma, atualiza a
-- seta bússola nos clientes e remove as armas no fim da onda.
-- ============================================================

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Dados = require(ReplicatedStorage.DadosLabirinto)
local DadosPers = require(ReplicatedStorage.DadosPerseguidores)

local eventoArma = ReplicatedStorage:WaitForChild("AtualizarBatalha")
local eventoPontos = ReplicatedStorage:WaitForChild("AtualizarPerseguidoresMortos")

local GerenciadorArmas = {}

local armasAtivas = {}
local jogadoresArmados = {}

-- ============================================================
-- UTILITÁRIOS
-- ============================================================

local function escolherCelulasArma(quantidade)
	local celulas = Dados.obterCelulasAbertas()
	local escolhidas = {}
	local posOcupadas = {}

	-- Pega  posições dos jogadores online
	local posJogadores = {}
	for _, jogador in ipairs(Players:GetPlayers()) do
		local char = jogador.Character
		if char then
			local root = char:FindFirstChild("HumanoidRootPart")
			if root then
				table.insert(posJogadores, root.Position)
			end
		end
	end

	-- Ordena células por proximidade aos jogadores (mais perto primeiro)
	table.sort(celulas, function(a, b)
		local distA, distB = math.huge, math.huge
		for _, pos in ipairs(posJogadores) do
			distA = math.min(distA, (a.posicao - pos).Magnitude)
			distB = math.min(distB, (b.posicao - pos).Magnitude)
		end
		return distA < distB
	end)

	-- Pega células entre 30 e 80 studs do jogador (nem no pé, nem longe demais)
	for _, cel in ipairs(celulas) do
		local distMin = math.huge
		for _, pos in ipairs(posJogadores) do
			distMin = math.min(distMin, (cel.posicao - pos).Magnitude)
		end

		if distMin >= 30 and distMin <= 80 then
			if Dados.posicaoEhValida(cel.posicao, posOcupadas, 8) then
				table.insert(escolhidas, cel)
				table.insert(posOcupadas, cel.posicao)
				if #escolhidas >= quantidade then
					break
				end
			end
		end
	end

	-- Fallback: se não achou nada no raio, pega a mais próxima disponível
	if #escolhidas == 0 then
		for _, cel in ipairs(celulas) do
			if Dados.posicaoEhValida(cel.posicao, posOcupadas, 8) then
				table.insert(escolhidas, cel)
				if #escolhidas >= quantidade then
					break
				end
			end
		end
	end

	return escolhidas
end

-- Retorna a arma disponivel mais proxima de uma posição
local function armaMaisProxima(posicao)
	local melhor = nil
	local melhorDist = math.huge

	for _, arma in ipairs(armasAtivas) do
		if not arma.ocupada then
			local dist = (posicao - arma.posicao).Magnitude
			if dist < melhorDist then
				melhorDist = dist
				melhor = arma
			end
		end
	end

	return melhor
end

-- Atualiza a seta bussola para todos os jogadores
local function atualizarSetas()
	for _, jogador in ipairs(Players:GetPlayers()) do
		-- Jogador armado não precisa de seta
		if not jogadoresArmados[jogador.UserId] then
			local char = jogador.Character
			if char then
				local root = char:FindFirstChild("HumanoidRootPart")
				if root then
					local arma = armaMaisProxima(root.Position)
					if arma then
						-- Manda posição da arma mais próxima para o cliente
						-- O cliente vai calcular a direção e mostrar a seta
						eventoArma:FireClient(jogador, "seta", arma.posicao)
					end
				end
			end
		end
	end
end

local function criarToolEquipada(template)
	local clone = template:Clone()
	local tool

	if clone:IsA("Tool") then
		tool = clone
	elseif clone:IsA("BasePart") then
		tool = Instance.new("Tool")
		tool.Name = clone.Name
		clone.Name = "Handle"
		clone.Parent = tool
	else
		tool = Instance.new("Tool")
		tool.Name = clone.Name
		for _, filho in ipairs(clone:GetChildren()) do
			filho.Parent = tool
		end
		clone:Destroy()
	end

	-- Garante uma BasePart chamada "Handle" diretamente dentro da Tool
	local handle = tool:FindFirstChild("Handle")
	if not (handle and handle:IsA("BasePart")) then
		for _, desc in ipairs(tool:GetDescendants()) do
			if desc:IsA("BasePart") and desc.Name ~= "Detector" then
				handle = desc
				break
			end
		end
		if not handle then
			handle = tool:FindFirstAncestorWhichIsA("BasePart", true)
		end
		if handle then
			handle.Name = "Handle"
			handle.Parent = tool
		end
	end

	tool.RequiresHandle = (handle ~= nil)
	tool.CanBeDropped = false

	if handle then
		for _, parte in ipairs(tool:GetDescendants()) do
			if parte:IsA("BasePart") then
				parte.Anchored = false
				parte.CanCollide = false
				parte.Massless = true
				if parte ~= handle then
					local weld = Instance.new("WeldConstraint")
					weld.Part0 = handle
					weld.Part1 = parte
					weld.Parent = handle
				end
			end
		end
	end

	tool.Grip = CFrame.new(0, 0, -2.5) * CFrame.Angles(math.rad(95), 0, 0)

	return tool
end
	--| ( Spawn das armas ) |--

function GerenciadorArmas.spawnar()
	while Dados.grid == nil do
		task.wait(0.1)
	end

	local template = ReplicatedStorage:FindFirstChild(DadosPers.NOME_MODEL_ARMA)
	if not template then
		warn(
			"[Arma] ou como pode se chamar "
				.. DadosPers.NOME_MODEL_ARMA
				.. " esta perdido. ultimo encontrado em ReplicatedStorage. se tiver alguma informação. abre esse codigo."
		)
		return
	end

	local pasta = workspace:FindFirstChild("ArmasAtivas")
		or (function()
			local p = Instance.new("Folder")
			p.Name = "ArmasAtivas"
			p.Parent = workspace
			return p
		end)()

	local quantidade = math.max(1, #Players:GetPlayers())
	local celulas = escolherCelulasArma(quantidade)

	for _, cel in ipairs(celulas) do
		local clone = template:Clone()

		for _, s in ipairs(clone:GetDescendants()) do
			if s:IsA("Script") or s:IsA("LocalScript") then
				s.Disabled = true
			end
		end

		clone.Parent = pasta

		if clone.PrimaryPart then
			clone:PivotTo(CFrame.new(cel.posicao))
			-- Garante que a espada fique suspensa/visivel sem despencar no abismo
			for _, parte in ipairs(clone:GetDescendants()) do
				if parte:IsA("BasePart") then
					parte.Anchored = true
				end
			end
		else
			warn("[Armas] a espada não tem parte primaria colocada. vai la e coloca seu preguiçoso")
		end

		for _, parte in ipairs(clone:GetDescendants()) do
			if parte:IsA("BasePart") then
				parte.Material = Enum.Material.Neon
			end
		end

		-- ── DEBUG: esfera vermelha marca a posição da célula ──
		local debug = Instance.new("Part")
		debug.Name = "DEBUG_ArmaPos"
		debug.Size = Vector3.new(2, 2, 2)
		debug.Position = cel.posicao
		debug.BrickColor = BrickColor.new("Bright red")
		debug.Anchored = true
		debug.CanCollide = false
		debug.Material = Enum.Material.Neon
		debug.Parent = workspace

		local entrada = { model = clone, posicao = cel.posicao, ocupada = false }
		table.insert(armasAtivas, entrada)

		if clone.PrimaryPart then 
			clone.PrimaryPart.Touched:Connect(function(outraParte)
				local personagem = outraParte.Parent
				local jogador = Players:GetPlayerFromCharacter(personagem)
				if not jogador then	return end
				if jogadoresArmados[jogador.UserId] then return end
				if entrada.ocupada then	return end

				local humanoid = personagem:FindFirstChildOfClass("Humanoid")
				if not humanoid then return end

				entrada.ocupada = true
				jogadoresArmados[jogador.UserId] = true

			-- Cria a versão FUNCIONAL da espada (scripts ativos) pro jogador
			local toolJogador = criarToolEquipada(template)
				toolJogador.Parent = jogador.Backpack
				humanoid:EquipTool(toolJogador)
				
				-- Limpa a espada se o jogador morrer com ela equipada
				local conexaoMorte
				conexaoMorte = humanoid.Died:Connect(function()
					GerenciadorArmas.desarmarJogador(jogador)
				end)

				eventoArma:FireClient(jogador, "armado", true)
				clone:Destroy()
			end)
		end
	end

	for _, jogador in ipairs(Players:GetPlayers()) do
		local char = jogador.Character
		if char then
			local root = char:FindFirstChild("HumanoidRootPart")
			if root then
				local arma = armaMaisProxima(root.Position)
				if arma then
					eventoArma:FireClient(jogador, "seta", arma.posicao)
				end
			end
		end
	end

	task.spawn(function()
		while #armasAtivas > 0 do
			atualizarSetas()
			task.wait(0.5)
		end
	end)
end

function GerenciadorArmas.desarmarJogador(jogador)
	jogadoresArmados[jogador.UserId] = nil

	local char = jogador.Character
	local toolChar = char and char:FindFirstChildOfClass("Tool")
	if toolChar then toolChar:Destroy() end

	local backpack = jogador:FindFirstChildOfClass("Backpack")
	local toolBackpack = backpack and backpack:FindFirstChildOfClass("Tool")
	if toolBackpack then toolBackpack:Destroy() end
	eventoArma:FireClient(jogador, "armado", false)
end

-- ============================================================
-- REGISTRAR GOLPE NO PERSEGUIDOR
-- ============================================================

local SOM_IMPACTO_ID = "rbxassetid://96948863449692"

function GerenciadorArmas.registrarGolpe(jogador, perseguidor)
	-- 1. Verifica se o jogador está armado
	if not jogadoresArmados[jogador.UserId] then
		return
	end

	local char = jogador.Character
	local root = char:FindFirstChild("HumanoidRootPart")
	local rootPers = perseguidor and perseguidor:FindFirstChild("HumanoidRootPart")

	-- 2. Valida as posições
	if not root or not rootPers then
		return
	end
	if (root.Position - rootPers.Position).Magnitude > 20 then
		return
	end

	-- 3. Verifica se o perseguidor ainda está vivo
	local hum = perseguidor:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return
	end

	-- 4. Consulta os golpes letais do hambúrger
	local golpesLetais = jogador:GetAttribute("GolpesLetais") or 0
	local dano

	if golpesLetais > 0 then
		dano = (hum.MaxHealth / DadosPers.GOLPES_PARA_MATAR) * 2
		jogador:SetAttribute("GolpesLetais", golpesLetais - 1)
	else
		dano = hum.MaxHealth / DadosPers.GOLPES_PARA_MATAR
	end

	-- 5. Aplica o dano
	hum.Health = math.max(0, hum.Health - dano)

	-- 6. Som de impacto (Toca no jogador para não cortar se o inimigo morrer no 4º golpe)
	if SOM_IMPACTO_ID ~= "" then
		local som = Instance.new("Sound")
		som.SoundId = SOM_IMPACTO_ID
		som.Volume = 0.8
		som.PlaybackSpeed = math.random(95, 110) / 100
		som.Parent = root
		som:Play()
		som.Ended:Connect(function()
			som:Destroy()
		end)
		task.delay(2, function()
			if som.Parent then
				som:Destroy()
			end
		end)
	end

	-- 7. Atualiza a barra de vida
	local vidaRestante = hum.Health / hum.MaxHealth
	eventoArma:FireClient(jogador, "danoPerseguidor", vidaRestante)

	-- 8. Registra a morte ou aplica flash + empurrão se ainda estiver vivo
	if hum.Health <= 0 then
		DadosPers.perseguidoresMortos += 1
		eventoPontos:FireAllClients(DadosPers.perseguidoresMortos, jogador.Name)
		perseguidor:Destroy()
	else
		-- Flash vermelho / branco rapido no inimigo
		local flashAntigo = perseguidor:FindFirstChild("FlashDano")
		if flashAntigo then
			flashAntigo:Destroy()
		end

		local flash = Instance.new("Highlight")
		flash.Name = "FlashDano"
		flash.FillColor = Color3.fromRGB(255, 60, 60)
		flash.FillTransparency = 0.25
		flash.OutlineColor = Color3.new(1, 1, 1)
		flash.OutlineTransparency = 0
		flash.Parent = perseguidor

		task.delay(0.14, function()
			if flash and flash.Parent then
				flash:Destroy()
			end
		end)

		-- Empurrão (knockback) só na horizontal
		local direcao = (rootPers.Position - root.Position) * Vector3.new(1, 0, 1)
		if direcao.Magnitude > 0.05 then
			direcao = direcao.Unit

			local att = Instance.new("Attachment")
			att.Parent = rootPers

			local lv = Instance.new("LinearVelocity")
			lv.Attachment0 = att
			lv.ForceLimitMode = Enum.ForceLimitMode.PerAxis
			lv.MaxAxesForce = Vector3.new(25000, 0, 25000)
			lv.VectorVelocity = direcao * 35
			lv.Parent = rootPers

			task.delay(0.14, function()
				if lv and lv.Parent then
					lv:Destroy()
				end
				if att and att.Parent then
					att:Destroy()
				end
			end)
		end
	end
end

-- ============================================================
-- REMOVER ARMAS (fim da onda)
-- ============================================================

function GerenciadorArmas.remover()
	for userId in pairs(jogadoresArmados) do
		local jogador = Players:GetPlayerByUserId(userId)
		if jogador then
			GerenciadorArmas.desarmarJogador(jogador)
		end
	end

	local pasta = workspace:FindFirstChild("ArmasAtivas")
	if pasta then
		pasta:Destroy()
	end
	armasAtivas = {}
	jogadoresArmados = {}

	for _, jogador in ipairs(Players:GetPlayers()) do
		eventoArma:FireClient(jogador, "removerSeta", true)
	end
end

-- ============================================================
-- VERIFICA SE JOGADOR ESTÁ ARMADO (usado pelo GerenciadorPerseguidores)
-- ============================================================

function GerenciadorArmas.estaArmado(userId)
	return jogadoresArmados[userId] == true
end

return GerenciadorArmas