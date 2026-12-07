%% deepLearning_wave_crossDay2026.m
% 2026/11/20 で学習し, 2026/11/26 (同じ装置の構成, 別の日, 主に別の流量条件) でテストする.
% 3つのモデルを比較する: ボイド率のみ / 差圧のみ / ボイド率+差圧.
% 設定は卒論と同じ: 4秒 (400点), 学習もテストも1点ずつずらす, 30エポック固定 (検証なし), 標準化は学習データから.
%
% ラベル:
%   single : 流動様式が1つ.
%   mixed  : 混在. 主の流動様式 (R1) と, R1 か R2 のどちらでも正解とする場合の両方を出す.
%   trans  : 遷移で主が決められない. R1 か R2 のどちらかなら正解.
%   out    : 主の流動様式が学習に無い (波状流, 環状流). 正解率の対象外. 判定の割合だけ出す.
%
% SHAP: 各信号を「4秒の平均」と「平均からの変動」に分け, それぞれを1つの要素として厳密な Shapley 値を計算する.
%   (要素を学習データ (背景) のものに置き換えたときの, 主の流動様式の確率の変化)
%
% SHAP (卒論と同じ方法, ボイド率+差圧のモデルのみ): 11_explainability の関数をそのまま使う.
%   信号ごと (2要素) と 5つの統計量. 背景100個とクエリ (流動様式ごとに50個) はテストデータから抽出する.
%   対象は流動様式が単一の条件と, 層状流の L0.3G0.5. 反復 (seed) ごとに学習し直したモデルで計算する.
%
% 使い方 (リポジトリのルートで):
%   matlab -batch "quickTest = true; deepLearning_wave_crossDay2026"   % 動作確認 (数分)
%   matlab -batch "deepLearning_wave_crossDay2026"                     % 本番
% データ: resources/data/20261120/<条件>/ALLDATA.csv, resources/data/20261126/<条件>/ALLDATA.csv
% 出力: results/crossDay2026/<日時>/

clearvars -except quickTest runSeeds;
close all hidden;
addpath(genpath(pwd));
if ~exist("quickTest", "var"), quickTest = false; end
if ~exist("runSeeds", "var"), runSeeds = 1:5; end

cfg.freq = 100; cfg.dataWidth = 400; cfg.trainStride = 1; cfg.testStride = 1;
cfg.learnRate = 0.001; cfg.maxEpoch = 30; cfg.batchSize = 64; cfg.hidden = 320;
cfg.numBgPerClass = 15; cfg.numQuery = 40;     % SHAP: 背景は流動様式ごとに15, 説明するデータは条件ごとに40
cfg.thesisBg = 100; cfg.thesisQuery = 50;      % 卒論と同じSHAP: 背景100, クエリは流動様式ごとに50
cfg.thesisPoolPerCond = 200;                   % 抽出元: 条件ごとに等間隔に200個
if quickTest
    cfg.trainStride = 20; cfg.testStride = 50; cfg.maxEpoch = 2; cfg.numBgPerClass = 3; cfg.numQuery = 5;
    cfg.thesisBg = 5; cfg.thesisQuery = 2; cfg.thesisPoolPerCond = 20;
    runSeeds = 1;
end
classes = ["Bubbly", "Plug", "Slug", "Stratified"];
models = struct("name", {"VF", "dP", "VF_dP"}, "channels", {1, 2, [1 2]});

outDir = fullfile("results", "crossDay2026", string(datetime("now", "Format", "yyyyMMdd_HHmm")));
if quickTest, outDir = outDir + "_quick"; end
mkdir(outDir);

%% 1. テスト条件のラベル (11/26, 動画の観察)
% 条件, R1, R2 (複数は | で区切る), 区分
L = [
    "L1G10"    "Plug"       "Slug"        "trans"
    "L1G15"    "Plug"       "Slug"        "trans"
    "L1G20"    "Plug"       "Slug"        "trans"
    "L1G30"    "Slug"       ""            "mixed"
    "L2G10"    "Slug"       "Plug"        "mixed"
    "L2G15"    "Slug"       ""            "single"
    "L2G20"    "Slug"       ""            "single"
    "L3G5"     "Plug"       ""            "single"
    "L3G7"     "Plug"       "Slug"        "trans"
    "L3G10"    "Slug"       "Plug"        "mixed"
    "L3G15"    "Slug"       ""            "single"
    "L5G4"     "Slug"       ""            "single"
    "L5G6"     "Slug"       "Bubbly"      "mixed"
    "L5G20"    "Slug"       ""            "single"
    "L6G6"     "Slug"       "Bubbly"      "mixed"
    "L6G10"    "Slug"       ""            "single"
    "L6G15"    "Slug"       ""            "single"
    "L8G3"     "Bubbly"     ""            "single"
    "L8G5"     "Bubbly"     ""            "single"
    "L8G7"     "Bubbly"     ""            "single"
    "L10G1"    "Bubbly"     ""            "single"
    "L0.3G0.5" "Stratified" "Slug|Plug"   "mixed"
    "L0.5G40"  "Wavy"       "Slug"        "out"
    "L0.5G50"  "Wavy"       "Slug"        "out"
    "L0.5G55"  "Wavy"       "Slug"        "out"
    "L3G70"    "Annular"    ""            "out"
    ];
testConds = L(:, 1)';

%% 2. データの取り込み
trainS = loadWaveSeries("20261120", Conditions.c20_2026, Labels.c20_2026_normal, CorrectConditions.c20_2026_liquidChange, cfg.freq);
testS = loadWaveSeries("20261126", testConds, testConds, extractBefore(testConds, "G"), cfg.freq);
assert(all(ismember([trainS.regime], classes)), "学習の流動様式ラベルを確認してください");
nTest = numel(testS);
seen = ismember(testConds, [trainS.cond]);   % 学習と同じ流量条件か
plotMeans(trainS, testS, L, fullfile(outDir, "meanVF_meandP.png"));

%% 3. 学習・テスト・SHAP
acc = table(); shapT = table(); thCh = table(); thSt = table();
for seed = runSeeds
    for m = 1:numel(models)
        name = string(models(m).name); ch = models(m).channels;
        fprintf("\n##### seed %d, %s #####\n", seed, name);
        rng(seed);
        Xtr = {}; Ytr = strings(0, 1);
        nPer = min(arrayfun(@(s) numWindows(numel(s.vf), cfg.dataWidth, cfg.trainStride), trainS));
        for i = 1:numel(trainS)
            W = makeWindows(trainS(i).vf, trainS(i).dp, cfg.dataWidth, cfg.trainStride);
            Xtr = [Xtr; W(round(linspace(1, numel(W), nPer)))]; %#ok<AGROW>
            Ytr = [Ytr; repmat(trainS(i).regime, nPer, 1)]; %#ok<AGROW>
        end
        Xtr = toArray(Xtr); Xtr = Xtr(ch, :, :);
        mu = mean(Xtr, [2 3]); sg = std(Xtr, 0, [2 3]);
        Xtr = (Xtr - mu) ./ sg;

        layers = [sequenceInputLayer(numel(ch), "Name", "Seq")
                  bilstmLayer(cfg.hidden, "OutputMode", "last", "Name", "biLSTM")
                  fullyConnectedLayer(numel(classes), "Name", "fc")
                  softmaxLayer("Name", "softmax")];
        [net, history] = trainBiLSTM(dlnetwork(layers), Xtr, Ytr, zeros(numel(ch), cfg.dataWidth, 0, "single"), strings(0, 1), ...
            classes, cfg.learnRate, cfg.maxEpoch, cfg.batchSize, Inf);
        save(fullfile(outDir, sprintf("net_%s_seed%d.mat", name, seed)), "net", "classes", "mu", "sg", "history");

        % テスト
        Xte = cell(nTest, 1);
        for i = 1:nTest
            X = toArray(makeWindows(testS(i).vf, testS(i).dp, cfg.dataWidth, cfg.testStride));
            Xte{i} = (X(ch, :, :) - mu) ./ sg;
            P = predictArray(net, Xte{i});
            [~, k] = max(P, [], 2);
            pred = reshape(classes(k), [], 1);
            accept = [L(i, 2), split(L(i, 3), "|")'];
            row = table(seed, name, testConds(i), L(i, 2), L(i, 3), L(i, 4), seen(i), numel(pred), ...
                100 * mean(pred == L(i, 2)), 100 * mean(ismember(pred, accept)), ...
                'VariableNames', {'Seed', 'Model', 'Condition', 'R1', 'R2', 'Type', 'SeenCondition', 'N', 'AccR1', 'AccEither'});
            for c = 1:numel(classes), row.("Ratio_" + classes(c)) = 100 * mean(pred == classes(c)); end
            if L(i, 4) == "out", row.AccR1 = NaN; row.AccEither = NaN; end
            if L(i, 4) == "trans", row.AccR1 = NaN; end
            acc = [acc; row]; %#ok<AGROW>
            fprintf("  %-9s %-6s: R1 %5.1f%%  R1かR2 %5.1f%%\n", testConds(i), L(i, 4), row.AccR1, row.AccEither);
        end
        writetable(acc, fullfile(outDir, "perCondition_perSeed.csv"));

        % SHAP
        bg = [];
        for c = classes
            idx = find(Ytr == c);
            bg = [bg; idx(randperm(numel(idx), cfg.numBgPerClass))]; %#ok<AGROW>
        end
        Xbg = Xtr(:, :, bg);
        for i = 1:nTest
            if L(i, 4) == "out", continue; end
            n = size(Xte{i}, 3);
            q = unique(round(linspace(1, n, min(n, cfg.numQuery))));
            [phi, phiCh] = shapleyMeanFluct(net, Xte{i}(:, :, q), Xbg, find(classes == L(i, 2)));
            sigNames = ["VF", "dP"]; sigNames = sigNames(ch);
            for s = 1:numel(ch)
                row = table(seed, name, testConds(i), L(i, 2), L(i, 4), sigNames(s), ...
                    mean(abs(phiCh(:, s))), mean(phiCh(:, s)), ...
                    mean(abs(phi(:, 2*s-1))), mean(phi(:, 2*s-1)), mean(abs(phi(:, 2*s))), mean(phi(:, 2*s)), ...
                    'VariableNames', {'Seed', 'Model', 'Condition', 'R1', 'Type', 'Signal', ...
                    'AbsChannel', 'Channel', 'AbsMean', 'Mean', 'AbsFluct', 'Fluct'});
                shapT = [shapT; row]; %#ok<AGROW>
            end
        end
        writetable(shapT, fullfile(outDir, "shap_perCondition_perSeed.csv"));

        % SHAP (卒論と同じ方法)
        if numel(ch) == 2
            tStart = tic;
            [ct, st] = shapThesis(net, Xte, L, classes, cfg, seed);
            thCh = [thCh; ct]; thSt = [thSt; st]; %#ok<AGROW>
            writetable(thCh, fullfile(outDir, "shapThesis_channel_perSeed.csv"));
            writetable(thSt, fullfile(outDir, "shapThesis_stats_perSeed.csv"));
            fprintf("  卒論と同じ方法のSHAP: %.1f 分\n", toc(tStart) / 60);
        end
    end
end

%% 4. 集計
report(acc, shapT, [models.name], classes, testConds, outDir);
reportThesis(thCh, thSt, outDir);
fprintf("保存しました: %s\n", outDir);

%% ---- ローカル関数 ----
function [ct, st] = shapThesis(net, Xte, L, classes, cfg, seed)
%   runShapRepeatedWave.m と同じ計算. 入力はモデルに合わせて標準化した波形.
    allVF = {}; allPr = {}; lab = strings(0, 1);
    for i = 1:numel(Xte)
        if ~(L(i, 4) == "single" || L(i, 1) == "L0.3G0.5"), continue; end
        n = size(Xte{i}, 3);
        for j = unique(round(linspace(1, n, min(n, cfg.thesisPoolPerCond))))
            allVF{end+1, 1} = double(Xte{i}(1, :, j)); %#ok<AGROW>
            allPr{end+1, 1} = double(Xte{i}(2, :, j)); %#ok<AGROW>
            lab(end+1, 1) = L(i, 2); %#ok<AGROW>
        end
    end
    allLabel = categorical(lab, classes);
    classList = categorical(classes(:), classes);
    % [2 x 400 x N] を直接作る (書式つき dlarray は次元が並べ替わるので, extractdata は使わない)
    forwardFcn = @(v, p) double(predictArray(net, toArray(cellfun(@(a, b) [a(:)'; b(:)'], v, p, "UniformOutput", false))));
    rng(seed);
    bgIdx = randperm(numel(allVF), min(cfg.thesisBg, numel(allVF)));
    channelFcn = @(k, q) computeShapleyChannelLevel(allVF, allPr, forwardFcn, k, bgIdx, q);
    statsFcn = @(k, q) computeShapleyPhysicalStats(allVF, allPr, forwardFcn, k, bgIdx, q);
    A = computeClassWiseShapley(channelFcn, 2, allLabel, classList, bgIdx, "MaxQueriesPerClass", cfg.thesisQuery);
    B = computeClassWiseShapley(statsFcn, 5, allLabel, classList, bgIdx, "MaxQueriesPerClass", cfg.thesisQuery);
    key = table(repmat(seed, numel(classes), 1), classes(:), 'VariableNames', {'Seed', 'FlowRegime'});
    ct = [key, array2table(A, 'VariableNames', {'VF', 'dP'})];
    st = [key, array2table(B, 'VariableNames', {'VF_mean', 'VF_std', 'Pr_mean', 'Pr_std', 'Pr_diffStd'})];
end

function reportThesis(thCh, thSt, outDir)
    c = groupsummary(thCh, "FlowRegime", ["mean", "std"], ["VF", "dP"]);
    c.VF_over_dP = c.mean_VF ./ c.mean_dP;
    s = groupsummary(thSt, "FlowRegime", ["mean", "std"], ["VF_mean", "VF_std", "Pr_mean", "Pr_std", "Pr_diffStd"]);
    writetable(c, fullfile(outDir, "shapThesis_channel_mean.csv"));
    writetable(s, fullfile(outDir, "shapThesis_stats_mean.csv"));
    fid = fopen(fullfile(outDir, "summary.txt"), "a", "n", "UTF-8");
    emit(fid, "\nSHAP (卒論と同じ方法, 平均|Shapley値|): ボイド率 / 差圧 / 比\n");
    for i = 1:height(c)
        emit(fid, "  %-10s %.3f / %.3f / %.2f\n", c.FlowRegime(i), c.mean_VF(i), c.mean_dP(i), c.VF_over_dP(i));
    end
    fclose(fid);
    fig = figure("Visible", "off", "Position", [0 0 800 500]);
    bar(categorical(c.FlowRegime), [c.mean_VF, c.mean_dP]); ylabel("Mean |SHAP value|");
    legend(["Void fraction", "Differential pressure"], "Location", "best");
    exportgraphics(fig, fullfile(outDir, "shapThesis_channel.png"), "Resolution", 200);
end

function P = predictArray(net, X)
    n = size(X, 3); batch = 1024; P = [];
    for s = 1:batch:n
        dlX = dlarray(X(:, :, s:min(s + batch - 1, n)), "CTB");
        if canUseGPU, dlX = gpuArray(dlX); end
        P = [P; gather(extractdata(predict(net, dlX)))']; %#ok<AGROW>
    end
end

function [phi, phiCh] = shapleyMeanFluct(net, Xq, Xbg, k)
%   phi   : [クエリ数 x 2*信号数]  並びは 信号1の平均, 信号1の変動, 信号2の平均, ...
%   phiCh : [クエリ数 x 信号数]    信号をまとめて1要素とした Shapley 値
    [C, W, nq] = size(Xq); nb = size(Xbg, 3); M = 2 * C;
    mq = mean(Xq, 2); fq = Xq - mq;
    mb = mean(Xbg, 2); fb = Xbg - mb;
    inS = false(2^M, M);
    for s = 1:2^M, inS(s, :) = logical(bitget(s - 1, 1:M)); end
    v = zeros(nq, 2^M);
    for q = 1:nq
        X = zeros(C, W, nb, 2^M, "single");
        for s = 1:2^M
            for c = 1:C
                if inS(s, 2*c-1), a = repmat(mq(c, 1, q), 1, 1, nb); else, a = mb(c, 1, :); end
                if inS(s, 2*c),   b = repmat(fq(c, :, q), 1, 1, nb); else, b = fb(c, :, :); end
                X(c, :, :, s) = a + b;
            end
        end
        P = predictArray(net, reshape(X, C, W, []));
        v(q, :) = mean(reshape(P(:, k), nb, []), 1);
    end
    phi = exactShapley(v, inS, num2cell(1:M));
    phiCh = exactShapley(v, inS, arrayfun(@(c) [2*c-1, 2*c], 1:C, "UniformOutput", false));
end

function phi = exactShapley(v, inS, groups)
%   groups{j} の要素をまとめて1人のプレイヤーとする. v の列の順は inS の行の順.
    G = numel(groups); M = size(inS, 2);
    column = @(players) 1 + sum(2.^([groups{players}, zeros(1, 0)] - 1), 2);
    phi = zeros(size(v, 1), G);
    for j = 1:G
        others = setdiff(1:G, j);
        for s = 0:2^numel(others) - 1
            S = others(logical(bitget(s, 1:numel(others))));
            w = factorial(numel(S)) * factorial(G - numel(S) - 1) / factorial(G);
            phi(:, j) = phi(:, j) + w * (v(:, column([S, j])) - v(:, column(S)));
        end
    end
    assert(size(inS, 1) == 2^M);
end

function plotMeans(trainS, testS, L, file)
    fig = figure("Visible", "off", "Position", [0 0 900 650]); hold on;
    regimes = ["Stratified", "Plug", "Slug", "Bubbly", "Wavy", "Annular"];
    colors = lines(numel(regimes));
    h = gobjects(0); names = strings(0);
    for r = 1:numel(regimes)
        a = trainS([trainS.regime] == regimes(r));
        b = testS(L(:, 2)' == regimes(r));
        if ~isempty(a)
            h(end+1) = scatter(arrayfun(@(s) mean(s.vf), a), arrayfun(@(s) mean(s.dp), a), 60, colors(r, :), "filled"); %#ok<AGROW>
            names(end+1) = regimes(r) + " (11/20)"; %#ok<AGROW>
        end
        if ~isempty(b)
            h(end+1) = scatter(arrayfun(@(s) mean(s.vf), b), arrayfun(@(s) mean(s.dp), b), 60, colors(r, :), "^", "LineWidth", 1.5); %#ok<AGROW>
            names(end+1) = regimes(r) + " (11/26)"; %#ok<AGROW>
        end
    end
    xlabel("Mean void fraction [-]"); ylabel("Mean differential pressure [kPa]");
    legend(h, names, "Location", "northeastoutside"); grid on;
    exportgraphics(fig, file, "Resolution", 200);
end

function report(acc, shapT, modelNames, classes, testConds, outDir)
    modelNames = string(modelNames);
    fid = fopen(fullfile(outDir, "summary.txt"), "w", "n", "UTF-8");
    seeds = unique(acc.Seed)';
    emit(fid, "学習 11/20 → テスト 11/26 (反復 %d回の平均 ± 標準偏差, %%). 条件ごとの値を平均 (条件の重みは同じ)\n", numel(seeds));
    unseen = ~acc.SeenCondition;
    groups = {
        "単一の条件 (学習に無い流量)",           acc.Type == "single" & unseen, "AccR1"
        "単一の条件 (学習と同じ流量: L10G1)",     acc.Type == "single" & ~unseen, "AccR1"
        "混在の条件 (主の流動様式)",             acc.Type == "mixed", "AccR1"
        "混在の条件 (どちらでも正解)",           acc.Type == "mixed", "AccEither"
        "遷移の条件 (どちらでも正解)",           acc.Type == "trans", "AccEither"
        "対象の全条件 (どちらでも正解)",         acc.Type ~= "out", "AccEither"
        };
    for g = 1:size(groups, 1)
        emit(fid, "\n%s\n", groups{g, 1});
        for mdl = modelNames
            x = arrayfun(@(s) mean(acc.(groups{g, 3})(groups{g, 2} & acc.Model == mdl & acc.Seed == s)), seeds);
            emit(fid, "  %-6s %5.1f ± %.1f\n", mdl, mean(x), std(x));
        end
    end
    emit(fid, "\n単一の条件の流動様式ごと (L10G1 を含む)\n");
    for mdl = modelNames
        emit(fid, "  %-6s", mdl);
        for c = classes
            m = acc.Type == "single" & acc.Model == mdl & acc.R1 == c;
            if any(m), emit(fid, "  %s %.1f (%d条件)", c, mean(acc.AccR1(m)), numel(unique(acc.Condition(m)))); end
        end
        emit(fid, "\n");
    end

    cols = ["AccR1", "AccEither", "Ratio_" + classes];
    mc = groupsummary(acc, ["Model", "Condition", "R1", "R2", "Type"], "mean", cols);
    writetable(mc, fullfile(outDir, "perCondition_mean.csv"));
    emit(fid, "\n条件ごと: R1かR2の正解率 / 判定の割合 [%s]\n", strjoin(classes, " "));
    for cnd = testConds
        for mdl = modelNames
            r = mc(mc.Condition == cnd & mc.Model == mdl, :);
            ratio = r{1, "mean_Ratio_" + classes};
            emit(fid, "  %-9s %-6s %-6s %5.1f | %s\n", cnd, r.Type, mdl, r.mean_AccEither, sprintf("%5.1f ", ratio));
        end
    end

    % 層状流は単一の条件が無いので, 混在の L0.3G0.5 (主が層状流) を使う
    ms = groupsummary(shapT(shapT.Type == "single" | shapT.Condition == "L0.3G0.5", :), ["Model", "R1", "Signal"], "mean", ["AbsChannel", "AbsMean", "AbsFluct", "Mean", "Fluct"]);
    msc = groupsummary(shapT, ["Model", "Condition", "R1", "Type", "Signal"], "mean", ["AbsChannel", "AbsMean", "AbsFluct", "Channel", "Mean", "Fluct"]);
    writetable(ms, fullfile(outDir, "shap_perRegime_single.csv"));
    writetable(msc, fullfile(outDir, "shap_perCondition_mean.csv"));
    emit(fid, "\nSHAP (単一の条件 + 層状流は L0.3G0.5, 平均|Shapley値|): 信号全体 / 平均 / 変動\n");
    for i = 1:height(ms)
        emit(fid, "  %-6s %-10s %-3s %.3f / %.3f / %.3f\n", ms.Model(i), ms.R1(i), ms.Signal(i), ms.mean_AbsChannel(i), ms.mean_AbsMean(i), ms.mean_AbsFluct(i));
    end
    fclose(fid);

    % 条件ごとの正解率 (R1かR2) と判定の割合
    targets = testConds(arrayfun(@(c) any(mc.Condition == c & mc.Type ~= "out"), testConds));
    A = zeros(numel(targets), numel(modelNames));
    for i = 1:numel(targets)
        for j = 1:numel(modelNames)
            A(i, j) = mc.mean_AccEither(mc.Condition == targets(i) & mc.Model == modelNames(j));
        end
    end
    fig = figure("Visible", "off", "Position", [0 0 1400 450]);
    bar(categorical(targets, targets), A); ylabel("Accuracy [%]"); ylim([0 100]);
    legend(strrep(modelNames, "_", " + "), "Location", "southoutside", "Orientation", "horizontal");
    exportgraphics(fig, fullfile(outDir, "accuracy_perCondition.png"), "Resolution", 200);
    for mdl = modelNames
        R = zeros(numel(testConds), numel(classes));
        for i = 1:numel(testConds)
            R(i, :) = mc{mc.Condition == testConds(i) & mc.Model == mdl, "mean_Ratio_" + classes};
        end
        fig = figure("Visible", "off", "Position", [0 0 1400 450]);
        bar(categorical(testConds, testConds), R, "stacked"); ylabel("Predicted ratio [%]"); ylim([0 100]);
        legend(classes, "Location", "eastoutside"); title(strrep(mdl, "_", " + "));
        exportgraphics(fig, fullfile(outDir, "ratio_" + mdl + ".png"), "Resolution", 200);
    end

    % SHAP の図 (ボイド率+差圧)
    r = ms(ms.Model == "VF_dP", :);
    regimes = unique(r.R1, "stable");
    V = zeros(numel(regimes), 4);
    for i = 1:numel(regimes)
        v = r(r.R1 == regimes(i) & r.Signal == "VF", :); p = r(r.R1 == regimes(i) & r.Signal == "dP", :);
        V(i, :) = [v.mean_AbsMean, v.mean_AbsFluct, p.mean_AbsMean, p.mean_AbsFluct];
    end
    fig = figure("Visible", "off", "Position", [0 0 800 500]);
    bar(categorical(regimes), V); ylabel("Mean |SHAP value|");
    legend(["VF mean", "VF fluctuation", "dP mean", "dP fluctuation"], "Location", "best");
    exportgraphics(fig, fullfile(outDir, "shap_VF_dP.png"), "Resolution", 200);
    type(fullfile(outDir, "summary.txt"));
end

function emit(fid, varargin)
    s = sprintf(varargin{:});
    fprintf("%s", s);
    fprintf(fid, "%s", s);
end
