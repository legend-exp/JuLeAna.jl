"""
    p_process_stability_plots_phy(processing_config, l200::LegendData, period::DataPeriod;
        reprocess::Bool=false, timeout::Real=0, only_first_period::Bool=true, plot_groups=STABILITY_PLOT_GROUPS)

Plot the stability of the HPGe detectors (`geds`) per partition from `phy` data, for all
partitions that contain `period`.

The plots are the same as in `process_stability_plots_phy`, but the data of all runs of a
detector's partition are shown together. Each plot is made and logged separately; a failing
plot does not stop the others.

Plot groups (keyword `plot_groups`, see [`STABILITY_PLOT_GROUPS`](@ref)):
- `data_cleaning`: `stability_gain_stability` per detector and partition;
- `partitioning`: `stability_fep_position`, `stability_psd_pull_Tl208DEP`, `stability_psd_pull_Tl208SEP`,
  `stability_aoe_fast_shift`, `stability_aoe_slow_drift`, `stability_aoe_detector`, with their flags;
- `overview`: `stability_fwhm_qbb` and the per-detector plots of the raw quantities (`stability_time_vs_*`,
  `stability_e10410_hist`, `stability_pulser_rate`).
The data of the partitions are read only for `data_cleaning` or `overview`, the cal run parameters only for
`partitioning` or `overview`.

Overview figures of the period from the calibration parameters of its analysis `cal` runs (detector × run, a black bar
where a detector's cal partition changes, built once on their own axes):
- the Tl-208 FEP position of `e_type` relative to its median over the runs of the same cal partition in the period;
- the FWHM at `Qbb` of `e_type`;
- the PSD survival fraction of the Tl-208 DEP and SEP, run minus partition value in units of the run uncertainty, for the
  `psd_classifiers` entry of the PSD config whose A/E classifier is `<aoe_type>_classifier`, cut `psd_cut`;
- the A/E Compton-band position μ and width σ at `Qbb` of `aoe_type` (run-level A/E calibration, the stored `func` of
  `μ_compton` and `σ_compton`): the fast shift |μ − μ of the previous run| / σ and the slow drift (μ − μ of the first run
  of the cal partition in the period) / mean σ of the partition. A fast shift above 0.25, the split rule of the earlier
  A/E stability check, is only shown, not flagged.
Detectors with usability `on` in a run are flagged there by a FEP deviation above `max_fep_deviation_pct`, a PSD pull
beyond `max_psd_pull` or an A/E slow drift beyond `max_aoe_drift`; a detector with a flagged A/E drift gets its
four-panel A/E figure below the debug plot level.

# Inputs
- `dsp` tier (`DataTier(:jldsp)`) of the `phy` data of all runs of each detector's partition,
  fields `timestamp`, `blmean`, `blsigma` and `e_10410`; events with non-finite values are
  dropped.
- `jlqcs` tier field `is_single_pulse` of the detector, over the same runs.
- `jlaux` tier fields `aux_trig` and the pulser energy (`stability_plots.puls_e_type`) of the
  pulser channel `stability_plots.puls_detector`, over the same runs. This is not
  `pulser.puls_detector`, the channel used for pulser tagging.
- `dataprod_config(l200).qc(filekey).stability_plots`: `n_ref` (number of events for the
  reference value), `n_smooth` (smoothing window of `20 * n_smooth` seconds), `Qbb`,
  `puls_detector` (the pulser channel, e.g. `PULS01ANA`) and `puls_e_type` (the `jlaux` field
  of the pulser energy, e.g. `e_10410`), `e_type` (energy type of the FEP and FWHM); optional `aoe_type` (default
  `aoe_mwa`), `psd_cut` (default `lq_ds`), `max_fep_deviation_pct` (default 0.05), `max_psd_pull` (default 3) and
  `max_aoe_drift` (default 0.75).
- Per analysis `cal` run of the period: `l200.par.rpars.ecal[period, run]`, `rpars.aoe[period, run]` and
  `rpars.psd[period, run]`, the partition values `l200.par.ppars.psd[det, part]` of each detector's cal partition, the
  PSD config (`psd_classifiers`, `aoe.e_type`) and the cal partitions of `channelinfo`. A missing parameter leaves a grey
  cell.

# Outputs
- Plots per detector and partition: `stability_time_vs_bl`, `stability_time_vs_blsigma`,
  `stability_time_vs_e10410`, `stability_e10410_hist`. If pulser-triggered events exist:
  `stability_time_vs_e10410_trig` and `stability_pulser_rate`. If more than `n_ref` finite
  pulser-triggered events pass `is_single_pulse`: `stability_gain_stability`. Only `stability_pulser_rate` and
  `stability_gain_stability` are saved below the debug plot level.
- Overview plots of the period (partition `<period>`, category `cal`, channel `geds`): `stability_fep_position`,
  `stability_fwhm_qbb`, `stability_psd_pull_Tl208DEP`, `stability_psd_pull_Tl208SEP`, `stability_aoe_fast_shift`,
  `stability_aoe_slow_drift`, with a dot where the detector has usability `ac` in that run; per detector
  `stability_aoe_detector` (below the debug plot level only if flagged).
- Partition report `stability_plots_phy`, with the overview plots and the flagged detector-runs.

No parameters are written.

# Keywords
- `reprocess`: only logged; plots are always remade and overwritten.
- `timeout`: seconds allowed per detector and partition in `parallel` (0 = no limit).
- `only_first_period`: if `true`, skip a detector whose partition starts in an earlier period
  than `period`; it is processed together with that earlier period. `run_processing` sets this
  to `true` when the previous period is also being processed.
- `plot_groups`: the plot groups to make, with their flags (default: all).

# Returns
`true` if at least one detector was skipped because of `only_first_period`, otherwise `false`.
"""
function p_process_stability_plots_phy(processing_config, l200::LegendData, period::DataPeriod; reprocess::Bool = false, timeout::Real = 0,
                                       only_first_period::Bool = true, plot_groups::AbstractVector{Symbol} = STABILITY_PLOT_GROUPS)
    @info "Process detector stability plots for partitions conatining period $period, plot groups $(join(plot_groups, ", "))"
    issubset(plot_groups, STABILITY_PLOT_GROUPS) ||
        throw(ArgumentError("plot_groups $plot_groups: only $(join(STABILITY_PLOT_GROUPS, ", ")) exist"))
    data_cleaning, partitioning, overview = (g in plot_groups for g in (:data_cleaning, :partitioning, :overview))

    rinfo = runinfo(l200, period) |> filterby(@pf $phy.is_analysis_run)
    @info "Loaded run info with $(length(rinfo)) runs"

    filekey = first(rinfo).phy.startkey
    @info "Found filekey $filekey"

    chinfo_unfolded = channelinfo(l200, period, :phy; system = :geds, explode_partitions = true) |>
                      detector_filter(processing_config, :p_process_stability_plots_phy)
    @info "Loaded channel info with $(length(chinfo_unfolded)) detector-partitions"

    if reprocess
        @info "Reprocess all detectors"
    end

    # create log line Tuple
    log_nt = NamedTuple{(:Detector, :usability, :psd_usability, :Partition, :Status, :Plot, :Error)}

    # get worker pool

    # get start time
    start_time = now()

    function det_stability_plots(chinfo_det::NamedTuple)
        ch = chinfo_det.channel
        det = chinfo_det.detector
        part = chinfo_det.partition

        @info "Processing detector $det ($ch) in partition $part"

        partinfo_det = partitioninfo(l200, det, part)
        filekey_det = first(getproperty(partinfo_det, :phy)).startkey

        if only_first_period && period != first(partinfo_det.period)
            @info "Skip $det in partition $part for period $period, as it starts in period $(first(partinfo_det.period))"
            log_det = log_nt((det, detector_status(chinfo_det.usability), detector_status(chinfo_det.psd_usability), part, process_skipped,
                              :all,
                              "Skipped, starts in period $(first(partinfo_det.period))"))
            return (processed = Dict(:all => false), log = Dict(:all => log_det), skipped = true)
        end

        qc_config = dataprod_config(l200).qc(filekey_det)
        @debug "Loaded QC config for $filekey_det: $(lstring(qc_config))"

        n_ref = qc_config.stability_plots.n_ref
        n_smooth = qc_config.stability_plots.n_smooth
        Qbb = qc_config.stability_plots.Qbb
        haskey(qc_config.stability_plots, :puls_e_type) || throw(ArgumentError("No stability_plots.puls_e_type in the QC config"))
        haskey(qc_config.stability_plots, :puls_detector) || throw(ArgumentError("No stability_plots.puls_detector in the QC config"))
        puls_e_type = Symbol(qc_config.stability_plots.puls_e_type)
        smooth_window = 20n_smooth * u"s"

        chinfo_puls = channelinfo(l200, filekey_det, Symbol(qc_config.stability_plots.puls_detector))
        det_puls = chinfo_puls.detector
        @debug "Loaded pulser channel info for partition $part: $chinfo_puls"

        data = @process_step "data loader" begin
            read_ldata((:timestamp, :blmean, :blsigma, :e_10410), l200, DataTier(:jldsp), :phy, partinfo_det, det)
        end

        puls = @process_step "pulser data loader" begin
            read_ldata((puls_e_type, :aux_trig), l200, DataTier(:jlaux), :phy, partinfo_det, det_puls)
        end
        puls_energy = getproperty(puls, puls_e_type)

        qc = @process_step "QC data loader" begin
            read_ldata((:is_single_pulse,), l200, DataTier(:jlqcs), :phy, partinfo_det, det).is_single_pulse
        end

        timestamp, time_s, bl_f, σbl, e10410, puls_e, aux_trig, single_pulse = @process_step "finite event filter" begin
            length(puls_energy) == length(data.timestamp) ||
                throw(DimensionMismatch("pulser data of $det_puls ($(length(puls_energy)) events) does not match the data of $det ($(length(data.timestamp)) events) in partition $part"))
            length(qc) == length(data.timestamp) ||
                throw(DimensionMismatch("QC data of $det ($(length(qc)) events) does not match its DSP data ($(length(data.timestamp)) events) in partition $part"))
            finite_data = isfinite.(data.timestamp) .&& isfinite.(data.blmean) .&& isfinite.(data.blsigma) .&& isfinite.(data.e_10410)
            timestamp = data.timestamp[finite_data]
            (timestamp, ustrip.(timestamp), float.(data.blmean[finite_data]), float.(data.blsigma[finite_data]),
             float.(data.e_10410[finite_data]), puls_energy[finite_data], puls.aux_trig[finite_data], qc[finite_data])
        end

        log_info_dict = Dict{Symbol,NamedTuple}()
        processed_dict = Dict{Symbol,Bool}()

        # Run, save, and log a plot without aborting the processor on failure.
        function run_plot(make_plot::Function, plot_name::Symbol)
            try
                @process_step "$plot_name plot" begin
                    p = make_plot()
                    save_plot(p, l200, part, filekey_det, det, plot_name)
                end
                log_info_dict[plot_name] = log_nt((det, detector_status(chinfo_det.usability), detector_status(chinfo_det.psd_usability),
                                                   part, ProcessStatus(1), plot_name, ""))
                processed_dict[plot_name] = true
            catch e
                e isa ProcessStepError || rethrow()
                log_info_dict[plot_name] = log_nt((det, detector_status(chinfo_det.usability), detector_status(chinfo_det.psd_usability),
                                                   part, ProcessStatus(0), plot_name,
                                                   "$(truncate_error(e.exception))"))
                processed_dict[plot_name] = false
            end
        end

        heatmap_kwargs = (bins = 600, figsize = (900, 600), xlabel = "Time (s)", colormap = :viridis, colorbarlabel = "Counts")

        overview && @debug_plot begin
            run_plot(:stability_time_vs_bl) do
                LegendMakie.lhist(time_s, bl_f; heatmap_kwargs..., ylabel = "Baseline (ADC)",
                                  title = get_plottitle(filekey_det, part, det, "Time vs Baseline"))
            end
        end

        overview && @debug_plot begin
            run_plot(:stability_time_vs_blsigma) do
                LegendMakie.lhist(time_s, σbl; heatmap_kwargs..., ylabel = "Baseline σ (ADC)", ylims = (0.0, 1000.0),
                                  title = get_plottitle(filekey_det, part, det, "Time vs Baseline σ"))
            end
        end

        overview && @debug_plot begin
            run_plot(:stability_time_vs_e10410) do
                LegendMakie.lhist(time_s, e10410; heatmap_kwargs..., ylabel = "E_10410 (ADC)", ylims = (0.0, 1e5),
                                  title = get_plottitle(filekey_det, part, det, "Time vs E_10410"))
            end
        end

        overview && @debug_plot begin
            run_plot(:stability_e10410_hist) do
                LegendMakie.lhist(e10410; bins = 0:1000:6e5, figsize = (900, 400), xlabel = "E_10410 (ADC)", ylabel = "Counts",
                                  yscale = log10, title = get_plottitle(filekey_det, part, det, "E_10410 Distribution"))
            end
        end

        mask_trig = aux_trig .== true
        if any(mask_trig)
            overview && @debug_plot begin
                run_plot(:stability_time_vs_e10410_trig) do
                    LegendMakie.lhist(time_s[mask_trig], e10410[mask_trig]; heatmap_kwargs..., ylabel = "E_10410 (ADC)",
                                      title = get_plottitle(filekey_det, part, det, "Time vs E_10410 (Pulser-Triggered)"))
                end
            end
            overview && run_plot(:stability_pulser_rate) do
                return LegendMakie.lplot(rate(timestamp[mask_trig], smooth_window); figsize = (900, 400), ylabel = "Pulser rate (Hz)",
                                         title = get_plottitle(filekey_det, part, det, "Pulser Rate"))
            end
        end

        # Pulser events with a second trigger in the trace read low in every channel and would pull the window means down.
        mask_gain = isfinite.(puls_e) .&& mask_trig .&& single_pulse
        if data_cleaning && count(mask_gain) > n_ref
            run_plot(:stability_gain_stability) do
                pulser_gain = smooth(relative(TimeEvolution(timestamp[mask_gain], puls_e[mask_gain]), n_ref), smooth_window)
                energy_gain = smooth(relative(TimeEvolution(timestamp[mask_gain], e10410[mask_gain]), n_ref), smooth_window)
                pulser_gain = TimeEvolution(pulser_gain.time, pulser_gain.values .* (Qbb / 100))
                energy_gain = TimeEvolution(energy_gain.time, energy_gain.values .* (Qbb / 100))

                p = LegendMakie.lplot(pulser_gain; figsize = (1000, 450), label = "Pulser", sigmas = (1,), ylabel = "ΔE (keV)",
                                      ylims = (-8, 8), title = get_plottitle(filekey_det, part, det, "Gain Stability"))
                ax = Makie.content(p[1, 1])
                LegendMakie.lplot!(ax, energy_gain; color = :red, label = "E_10410", sigmas = (1,))
                Makie.axislegend(ax; position = :rt)
                return p
            end
        elseif data_cleaning
            @warn "Not enough pulser statistics for gain plot: $det in partition $part"
        end

        return (processed = processed_dict, log = log_info_dict)
    end

    # execute in parallel
    result_stability = if data_cleaning || overview
        parallel(det_stability_plots, chinfo_unfolded, log_nt; timeout = timeout, retry = false,
                 process_name = "$period-p_process_stability_plots_phy")
    else
        []
    end

    @info "Finished stability plot generation"

    # --- overview figures of the period from the cal run parameters
    overview_log = NamedTuple{(:Channel, :Status, :Plot, :Error),Tuple{Symbol,ProcessStatus,Symbol,String}}[]
    flags = NamedTuple{(:Detector, :Run, :Plot, :Value),Tuple{Symbol,Symbol,Symbol,Float64}}[]
    rinfo_cal = runinfo(l200, period) |> filterby(@pf $cal.is_analysis_run)
    period_part = Symbol(string(period))
    function run_overview_plot(make_plot::Function, plot_name::Symbol, ch = :geds)
        status, message = try
            @process_step "$plot_name plot" begin
                save_plot(make_plot(), l200, period_part, first(rinfo_cal).cal.startkey, ch, plot_name)
            end
            ProcessStatus(1), ""
        catch e
            e isa ProcessStepError || rethrow()
            ProcessStatus(0), truncate_error(e.exception)
        end
        return push!(overview_log, (Channel = Symbol(ch), Status = status, Plot = plot_name, Error = message))
    end
    cal_pars = try
        @process_step "cal run parameters" begin
            if partitioning || overview
                isempty(rinfo_cal) && throw(ArgumentError("no analysis cal runs in $period"))
                stability_cal_parameters(processing_config, l200, period, rinfo_cal, dataprod_config(l200).qc(filekey).stability_plots)
            end
        end
    catch e
        e isa ProcessStepError || rethrow()
        push!(overview_log, (Channel = :geds, Status = ProcessStatus(0), Plot = :cal_parameters, Error = truncate_error(e.exception)))
        nothing
    end
    if !isnothing(cal_pars)
        (; dets, strings, runs, usability, partition, fep, fwhm, dep_pull, sep_pull, aoe_μ, aoe_σ, settings) = cal_pars
        nd, nr = length(dets), length(runs)
        run_names = [Symbol(string(r)) for r in runs]
        run_axis = (xticks = (1:nr, string.(runs)), xlabel = "Run")
        ac = isequal.(usability, :ac)
        # x positions where a detector's cal partition changes
        borders = [[j - 0.5
                    for j in 2:nr if !ismissing(partition[i, j]) && !ismissing(partition[i, j-1]) && partition[i, j] != partition[i, j-1]]
                   for i in 1:nd]
        same_partition(i) = [findall(j -> isequal(partition[i, j], p), 1:nr) for p in unique(skipmissing(partition[i, :]))]
        flag!(M, plot_name, threshold) = append!(flags,
                                                 [(Detector = dets[i], Run = run_names[j], Plot = plot_name, Value = M[i, j])
                                                  for i in 1:nd, j in 1:nr if isequal(usability[i, j], :on) && abs(M[i, j]) > threshold])
        title(name) = get_plottitle(first(rinfo_cal).cal.startkey, period_part, :geds, name)

        fep_rel = fill(NaN, nd, nr)
        for i in 1:nd, js in same_partition(i)
            js = filter(j -> isfinite(fep[i, j]), js)
            isempty(js) || (fep_rel[i, js] .= 100 .* (fep[i, js] ./ median(fep[i, js]) .- 1))
        end
        partitioning && flag!(fep_rel, :stability_fep_position, settings.max_fep_deviation_pct)
        partitioning && run_overview_plot(:stability_fep_position) do
            return plot_detector_heatmap(fep_rel, dets, strings; run_axis..., borders, ac, colorrange = (-0.1, 0.1),
                                         colorbarlabel = "Tl-208 FEP position − median of the cal partition in the period (%)",
                                         title = title("FEP Position"))
        end
        overview && run_overview_plot(:stability_fwhm_qbb) do
            return plot_detector_heatmap(fwhm, dets, strings; run_axis..., borders, ac, colorrange = (2.0, 4.0), colormap = :viridis,
                                         colorbarlabel = "FWHM at Qββ (keV)", title = title("FWHM at Qbb"))
        end
        for (peak, pull) in (("Tl208DEP", dep_pull), ("Tl208SEP", sep_pull))
            plot_name = Symbol("stability_psd_pull_$peak")
            partitioning && flag!(pull, plot_name, settings.max_psd_pull)
            partitioning && run_overview_plot(plot_name) do
                return plot_detector_heatmap(pull, dets, strings; run_axis..., borders, ac, colorrange = (-3, 3),
                                             colorbarlabel = "$peak survival fraction, (run − partition) / σ run",
                                             title = title("PSD Survival Fraction $peak"))
            end
        end

        fast, slow = fill(NaN, nd, nr), fill(NaN, nd, nr)
        for i in 1:nd
            js = findall(j -> isfinite(aoe_μ[i, j]) && isfinite(aoe_σ[i, j]), 1:nr)
            # within a cal partition only: a shift at a partition border is what the border is for
            for jj in same_partition(i)
                jj = intersect(jj, js)
                isempty(jj) && continue
                slow[i, jj] .= (aoe_μ[i, jj] .- aoe_μ[i, first(jj)]) ./ mean(aoe_σ[i, jj])
                for k in 2:length(jj)
                    fast[i, jj[k]] = abs(aoe_μ[i, jj[k]] - aoe_μ[i, jj[k-1]]) / aoe_σ[i, jj[k]]
                end
            end
        end
        n_flags = length(flags)
        partitioning && flag!(slow, :stability_aoe_slow_drift, settings.max_aoe_drift)
        aoe_flagged = Set(f.Detector for f in flags[(n_flags + 1):end])
        partitioning && run_overview_plot(:stability_aoe_fast_shift) do
            return plot_detector_heatmap(fast, dets, strings; run_axis..., borders, ac, colorrange = (0, 0.5), colormap = :viridis,
                                         colorbarlabel = "A/E |μ − μ previous run of the cal partition| / σ at Qββ ($(settings.aoe_type))",
                                         title = title("A/E Fast Shift"))
        end
        partitioning && run_overview_plot(:stability_aoe_slow_drift) do
            return plot_detector_heatmap(slow, dets, strings; run_axis..., borders, ac, colorrange = (-1, 1),
                                         colorbarlabel = "A/E (μ − μ first run of the cal partition) / ⟨σ⟩ at Qββ ($(settings.aoe_type))",
                                         title = title("A/E Slow Drift"))
        end
        # Four-panel A/E figure of a detector: μ, σ, fast shift with the 0.25 split rule, slow drift with the flag threshold.
        function plot_aoe_detector(i)
            fig = Makie.Figure(size = (1600, 1000))
            panels = (("μ at Qββ (before per-run normalization)", aoe_μ, nothing), ("σ at Qββ", aoe_σ, nothing),
                      ("|μ − μ previous| / σ", fast, [0.25]),
                      ("(μ − μ first) / ⟨σ⟩ partition", slow, [-settings.max_aoe_drift, settings.max_aoe_drift]))
            axes = map(enumerate(panels)) do (k, (ylabel, M, lines))
                ax = Makie.Axis(fig[fld1(k, 2), mod1(k, 2)]; ylabel, xticks = run_axis.xticks, xticklabelrotation = π / 4,
                                title = k == 1 ? get_plottitle(first(rinfo_cal).cal.startkey, period_part, dets[i], "A/E Stability") : "")
                isempty(borders[i]) || Makie.vlines!(ax, borders[i]; color = :black, linestyle = :dash, linewidth = 1)
                isnothing(lines) || Makie.hlines!(ax, lines; color = :red, linestyle = :dash)
                Makie.scatter!(ax, 1:nr, M[i, :])
                return ax
            end
            Makie.linkxaxes!(axes...)
            Makie.current_axis!(axes[2])  # the watermark goes right of the top-right panel
            LegendMakie.add_watermarks!(final = true)
            return fig
        end
        for i in 1:nd
            partitioning && any(isfinite, aoe_μ[i, :]) || continue
            if dets[i] in aoe_flagged
                run_overview_plot(() -> plot_aoe_detector(i), :stability_aoe_detector, dets[i])
            else
                @debug_plot run_overview_plot(() -> plot_aoe_detector(i), :stability_aoe_detector, dets[i])
            end
        end
    end

    report = lreport()
    lreport!(report, "# Main Log")
    lreport!(report,
             StructArray(var"Processor Status" = [master_status(processing_config, :p_process_stability_plots_phy, result_stability,
                                                                [nothing => (; log = row) for row in overview_log])]))
    lreport!(report, "Date of processing: $(utc_timestamp())")
    lreport!(report, "Total Processing time: $(canonicalize(now() - start_time))")
    lreport!(report, "# Metadata")
    lreport!(report, create_metadatatbl(filekey))
    if !isempty(result_stability)
        lreport!(report, "# Results")
        lreport!(report, create_logtbl(result_stability))
    end
    lreport!(report, "# Overview of the period")
    lreport!(report, StructArray(overview_log))
    lreport!(report, "# Flagged detector-runs")
    lreport!(report, isempty(flags) ? "None" : StructArray(flags))

    @info "Write log report"
    write_report(get_preportfilename(l200, filekey, :stability_plots_phy), report)
    @info report

    flush(stdout)
    return any(x -> get(last(x), :skipped, false), values(result_stability))
end

register_processor!(p_process_stability_plots_phy; detector_selection = false)
