classdef CapacitanceReference
    %CAPACITANCEREFERENCE 実験日ごとに, 静電容量の基準 (気相100%, 液相100%) を直接指定する.
    %   通常は resolveCapacitanceCalibration.m が G30_before_<液相条件> や <液相条件>G0 の記録を探すが,
    %   その名前の記録が無い日はここで指定する. 指定が無い日は従来どおり記録を探す.
    %
    %   2026/11/20 と 2026/11/26 (装置の構成は同じ):
    %     11/26 に記録した気相のみ (L0G30) の 144.5 fF と, 液相のみ (L5G0_ver2) の 330.4 fF を両日に使う.
    %     以前の11/20の解析は暫定値 (気相148 fF, 液相は test002 の約329.4 fF) を使っていた.

    methods (Static)
        function ref = forDate(date)
            % ref.gasRecord / ref.liquidRecord : 基準に使う記録名 ("" なら使わない)
            % ref.gasValue / ref.liquidValue   : 基準値 [F] (NaN なら使わない). 記録名より優先
            % 指定が無い日は空 ([]) を返す
            arguments
                date (1,1) string
            end
            ref = [];
            switch CapacitanceReference.normalizeDate(date)
                case {"20261120", "20261126"}
                    ref.gasRecord = "";
                    ref.gasValue = 144.5e-15;     % 11/26 L0G30
                    ref.liquidRecord = "";
                    ref.liquidValue = 330.4e-15;  % 11/26 L5G0_ver2
            end
        end

        function d = normalizeDate(date)
            % "261120" と "20261120" を同じ日として扱う
            arguments
                date (1,1) string
            end
            c = char(date);
            if numel(c) == 6
                d = "20" + string(c);
            else
                d = string(c);
            end
        end
    end
end
