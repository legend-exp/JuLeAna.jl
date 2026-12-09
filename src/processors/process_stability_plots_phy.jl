"""
    process_stability_plots_phy(processing_config, l200::LegendData, period::DataPeriod, run::DataRun;
        reprocess::Bool=false, timeout::Real=0, plot_groups=STABILITY_PLOT_GROUPS)

Plot the stability of the HPGe detectors (`geds`) over one run from `phy` data.

Plot groups (keyword `plot_groups`, see [`STABILITY_PLOT_GROUPS`](@ref)):
- `data_cleaning`: the gain check with `stability_gain_stability`, the QC acceptance check, the overview figures
  `stability_gain_overview`, `stability_blsigma_overview`, `stability_blmean_overview`, `stability_qc_acceptance` and the
  pulser-channel plots `stability_pulser_gain`, `stability_pulser_rate`;
- `overview`: the per-detector plots of the raw quantities (`stability_time_vs_*`, `stability_e10410_hist`, the
  per-detector `stability_pulser_rate`), all at the debug plot level;
- `partitioning`: none in this processor.

Without a plot of the selected groups (e.g. only `partitioning`, or only `overview` below the debug plot level), only a
report with status success is written.

For each processable detector, the following time-dependent quantities are plotted: baseline,
baseline sigma, the `e_10410` energy estimator, the pulser rate, and the gain stability: the
relative change of `e_10410` minus that of the pulser channel energy for pulser-triggered events
that pass `is_single_pulse`, scaled to keV at `Qbb`: a 2D histogram of the single events with their
mean per DAQ cycle on top. A detector with a cycle mean outside ±`max_deviation_fwhm` × FWHM at
`Qbb` gets a warning that names the cycles; cycles with fewer than `n_ref ÷ 10` pulser events are
not checked. The pulser channel's own gain is plotted once per run, from its in-time pulser
events. The gain plots mark the DAQ cycles of the run (dotted borders, cycle names as tick
labels). Each plot is made and logged separately; a failing plot does not stop the others.

Overview figures of all detectors (detector × DAQ cycle, built once after the per-detector step on their own axes): the
gain (cycle means as above), the baseline σ relative to its run median, at the debug plot level also the baseline mean
shift in units of the run median of the baseline σ; the QC acceptance per detector (pulser events passing
`is_single_pulse`, forced triggers without pulser passing `is_empty_trace || is_single_pulse`); and the pulser rate of
the pulser channel. Only detectors with usability `on` are flagged (warning): a gain deviation, or a QC acceptance below
`min_qc_acceptance_pct`; detectors with usability `ac` are labelled `(ac)` in these figures. The per-detector gain plot
is saved below the debug plot level only for a flagged detector.

# Inputs
- `dsp` tier (`DataTier(:jldsp)`) of the `phy` data of the run, per detector, fields `timestamp`,
  `blmean`, `blsigma` and `e_10410`; events with non-finite values are dropped.
- `jlqcs` tier fields `is_single_pulse`, `is_forced` and `is_empty_trace` of the detector.
- `jlaux` tier fields `aux_trig` and the pulser energy (`stability_plots.puls_e_type`) of the
  pulser channel `stability_plots.puls_detector`. This is not `pulser.puls_detector`, the
  channel used for pulser tagging.
- `dataprod_config(l200).qc(filekey).stability_plots`: `n_ref` (number of events for the
  reference value), `n_smooth` (window of the pulser rate, `20 * n_smooth` seconds), `Qbb`,
  `puls_detector` (the pulser channel, e.g. `PULS01ANA`) and `puls_e_type` (the `jlaux` field
  of the pulser energy, e.g. `e_10410`), `e_type` (the energy type of the FWHM) and
  `max_deviation_fwhm` (the warning threshold as a fraction of the FWHM at `Qbb`); optional
  `min_qc_acceptance_pct` (default 99).
- `l200.par.rpars.ecal[period, run]`: the FWHM at `Qbb` of `e_type` per detector; without it the
  detector is not checked.

# Outputs
- Plots per detector, at the debug plot level: `stability_time_vs_bl`, `stability_time_vs_blsigma`,
  `stability_time_vs_e10410`, `stability_e10410_hist`; if pulser-triggered events exist,
  `stability_time_vs_e10410_trig` and `stability_pulser_rate`; if more than `n_ref` finite
  pulser-triggered events pass `is_single_pulse`, `stability_gain_stability` (also below the debug level for a
  flagged detector).
- Overview plots (channel `geds`): `stability_gain_overview`, `stability_blsigma_overview`, `stability_qc_acceptance`,
  at the debug plot level `stability_blmean_overview`.
- Plots of the pulser channel: `stability_pulser_gain`, `stability_pulser_rate`.
- Run report `stability_plots_phy`, with the rows `stability_gain_check` and `stability_qc_acceptance` per detector
  (warning: flagged), the overview plots and the pulser livetime estimate (pulser events × median pulser spacing).

No parameters are written.

# Keywords
- `reprocess`: only logged; plots are always remade and overwritten.
- `timeout`: seconds allowed per detector in `parallel` (0 = no limit).
- `plot_groups`: the plot groups to make, with their checks (default: all).

# Returns
`nothing`.
"""
function process_stability_plots_phy(processing_config, l200::LegendData, period::DataPeriod, run::DataRun; reprocess::Bool = false,
                                     timeout::Real = 0, plot_groups::AbstractVector{Symbol} = STABILITY_PLOT_GROUPS)
    @info "Process detector stability plots for period $period and run $run, plot groups $(join(plot_groups, ", "))"
    issubset(plot_groups, STABILITY_PLOT_GROUPS) ||
        throw(ArgumentError("plot_groups $plot_groups: only $(join(STABILITY_PLOT_GROUPS, ", ")) exist"))
    data_cleaning, overview = :data_cleaning in plot_groups, :overview in plot_groups

    filekey = start_filekey(l200, (period, run, :phy))
    @info "Found filekey $filekey"

    # Without data_cleaning only the debug-level plots of overview are left; with none of them there is nothing to do.
    if !data_cleaning && !(overview && PLOT_LEVEL[] === :debug)
        @info "No plots of the plot groups $(join(plot_groups, ", ")) in this processor at plot level $(PLOT_LEVEL[])"
        report = lreport()
        lreport!(report, "# Main Log")
        lreport!(report, StructArray(var"Processor Status" = [process_succeeded]))
        lreport!(report, "Date of processing: $(utc_timestamp())")
        lreport!(report, "No plots of the plot groups $(join(plot_groups, ", ")) in this processor at plot level $(PLOT_LEVEL[]).")
        write_report(get_rreportfilename(l200, filekey, :stability_plots_phy), report)
        return flush(stdout)
    end

    chinfo = channelinfo(l200, filekey; system = :geds) |> detector_filter(processing_config, :process_stability_plots_phy)
    @info "Loaded channel info with $(length(chinfo)) detectors"

    qc_config = dataprod_config(l200).qc(filekey)
    @debug "Loaded QC config: $(lstring(qc_config))"

    n_ref = qc_config.stability_plots.n_ref
    n_smooth = qc_config.stability_plots.n_smooth
    Qbb = qc_config.stability_plots.Qbb
    haskey(qc_config.stability_plots, :puls_e_type) || throw(ArgumentError("No stability_plots.puls_e_type in the QC config"))
    haskey(qc_config.stability_plots, :puls_detector) || throw(ArgumentError("No stability_plots.puls_detector in the QC config"))
    haskey(qc_config.stability_plots, :e_type) || throw(ArgumentError("No stability_plots.e_type in the QC config"))
    haskey(qc_config.stability_plots, :max_deviation_fwhm) ||
        throw(ArgumentError("No stability_plots.max_deviation_fwhm in the QC config"))
    puls_e_type = Symbol(qc_config.stability_plots.puls_e_type)
    e_type = Symbol(qc_config.stability_plots.e_type)
    max_deviation_fwhm = qc_config.stability_plots.max_deviation_fwhm
    min_qc_acceptance = get(qc_config.stability_plots, :min_qc_acceptance_pct, 99.0)
    smooth_window = 20n_smooth * u"s"
    ecal_pars = l200.par.rpars.ecal[period, run]

    cycle_starts = [Dates.unix2datetime(fk.time.unixtime) for fk in run_filekeys(l200, period, run, :phy)]
    cycle_names = Dates.format.(cycle_starts, dateformat"yyyymmddTHHMMSS\Z")
    cycle_unixtimes = Dates.datetime2unix.(cycle_starts)
    n_cycles = length(cycle_starts)
    # Dotted lines at the cycle starts and the names of every few cycles as time-axis ticks.
    function mark_cycles!(ax)
        Makie.vlines!(ax.scene, Makie.convert_dim_value.(Ref(ax), 1, cycle_starts); color = :gray, linestyle = :dot, linewidth = 0.8,
                      dim_conversions = Makie.DimConversions())
        step = cld(length(cycle_starts), 15)
        ax.xticks = (cycle_starts[1:step:end], cycle_names[1:step:end])
        ax.xticklabelrotation = π / 4
        return ax.xlabel = "DAQ cycle"
    end
    # Windows per DAQ cycle, each from the cycle start to its last event, so that a data gap after a cycle stays empty.
    function cycle_edges(time)
        cycle = searchsortedlast.(Ref(cycle_starts), time)
        return sort(unique(vcat(cycle_starts, time[searchsortedlast.(Ref(cycle), unique(cycle))] .+ Millisecond(1))))
    end
    # Gain plot: 2D histogram of the single events (`events`, ΔE in keV) in the windows `edges`, behind their means `gain`
    # (markers joined by a line that breaks where no event comes for more than 10 minutes).
    function plot_gain(events, gain, edges, label, title; threshold = NaN)
        gaps = findall(diff(events.time) .> Dates.Minute(10))
        gap_times = events.time[gaps] .+ (events.time[gaps .+ 1] .- events.time[gaps]) .÷ 2
        order = sortperm(vcat(gain.time, gap_times))
        gain = TimeEvolution(vcat(gain.time, gap_times)[order],
                             vcat(gain.values, fill(oftype(first(gain.values), NaN), length(gaps)))[order])
        p = LegendMakie.lplot(gain; figsize = (1000, 450), plot = Makie.scatterlines!, markersize = 6, color = :cyan, label,
                              uncertainty_style = :none, ylabel = "ΔE (keV)", ylims = (-12, 12), title)
        ax = Makie.content(p[1, 1])
        time_edges = Makie.convert_dim_value.(Ref(ax), 1, edges)
        e_edges = -12:0.5:12
        hist = fit(Histogram, (Makie.convert_dim_value.(Ref(ax), 1, events.time), events.values), (time_edges, e_edges))
        hm = Makie.heatmap!(ax.scene, time_edges, e_edges, replace(float.(hist.weights), 0 => NaN); colormap = Makie.Reverse(:magma),
                            dim_conversions = Makie.DimConversions())
        Makie.translate!(hm, 0, 0, -2)
        Makie.Colorbar(p[1, 2], hm; label = "Pulser events")
        isnan(threshold) || Makie.hlines!(ax, [-threshold, threshold]; color = :blue, label = "Qββ ± $(max_deviation_fwhm) FWHM")
        mark_cycles!(ax)
        Makie.axislegend(ax; position = :rt, unique = true, backgroundcolor = (:white, 0.8))
        return p
    end

    chinfo_puls = channelinfo(l200, filekey, Symbol(qc_config.stability_plots.puls_detector))
    det_puls = chinfo_puls.detector
    @info "Loaded pulser channel info: $chinfo_puls"

    if reprocess
        @info "Reprocess all detectors"
    end

    log_nt = NamedTuple{(:Detector, :usability, :psd_usability, :Status, :Plot, :Error)}

    start_time = now()

    function det_stability_plots(chinfo_det::NamedTuple)
        ch = chinfo_det.channel
        det = chinfo_det.detector

        @info "Processing detector $det ($ch)"

        data = @process_step "data loader" begin
            read_ldata((:timestamp, :blmean, :blsigma, :e_10410), l200, DataTier(:jldsp), :phy, period, run, det)
        end

        puls = @process_step "pulser data loader" begin
            read_ldata((puls_e_type, :aux_trig), l200, DataTier(:jlaux), :phy, period, run, det_puls)
        end
        puls_energy = getproperty(puls, puls_e_type)

        qc_flags = @process_step "QC data loader" begin
            read_ldata((:is_single_pulse, :is_forced, :is_empty_trace), l200, DataTier(:jlqcs), :phy, period, run, det)
        end
        qc = qc_flags.is_single_pulse

        timestamp, time_s, bl_f, σbl, e10410, puls_e, aux_trig, single_pulse = @process_step "finite event filter" begin
            length(puls_energy) == length(data.timestamp) ||
                throw(DimensionMismatch("pulser data of $det_puls ($(length(puls_energy)) events) does not match the data of $det ($(length(data.timestamp)) events)"))
            length(qc) == length(data.timestamp) ||
                throw(DimensionMismatch("QC data of $det ($(length(qc)) events) does not match its DSP data ($(length(data.timestamp)) events)"))
            finite_data = isfinite.(data.timestamp) .&& isfinite.(data.blmean) .&& isfinite.(data.blsigma) .&& isfinite.(data.e_10410)
            timestamp = data.timestamp[finite_data]
            (timestamp, ustrip.(timestamp), float.(data.blmean[finite_data]), float.(data.blsigma[finite_data]),
             float.(data.e_10410[finite_data]), puls_energy[finite_data], puls.aux_trig[finite_data], qc[finite_data])
        end

        log_info_dict = Dict{Symbol,NamedTuple}()
        processed_dict = Dict{Symbol,Bool}()
        usability, psd_usability = detector_status(chinfo_det.usability), detector_status(chinfo_det.psd_usability)

        # QC acceptance over all events of the run, also those with non-finite DSP values.
        is_ft = qc_flags.is_forced .&& .!puls.aux_trig
        pulser_acceptance = 100 * count(qc .&& puls.aux_trig) / count(puls.aux_trig)
        forced_acceptance = 100 * count((qc_flags.is_empty_trace .|| qc) .&& is_ft) / count(is_ft)
        low_acceptance = any(<(min_qc_acceptance), (pulser_acceptance, forced_acceptance)) && chinfo_det.usability == :on
        if data_cleaning
            log_info_dict[:stability_qc_acceptance] = log_nt((det, usability, psd_usability,
                                                              low_acceptance ? process_warning : ProcessStatus(1),
                                                              :stability_qc_acceptance,
                                                              "Pulser $(round(pulser_acceptance; digits = 2)) %, forced trigger " *
                                                              "$(round(forced_acceptance; digits = 2)) %"))
            low_acceptance && @warn "$det ($ch): QC acceptance below $min_qc_acceptance %"
        end

        # Baseline per DAQ cycle: median shift in units of the run median of the baseline σ, and baseline σ / run median.
        blmean_cycle, blsigma_cycle, gain_cycle = fill(NaN, n_cycles), fill(NaN, n_cycles), fill(NaN, n_cycles)
        if data_cleaning && !isempty(bl_f)
            cycle = searchsortedlast.(Ref(cycle_unixtimes), time_s)
            bl_ref, σbl_ref = median(bl_f), median(σbl)
            for c in 1:n_cycles
                in_cycle = cycle .== c
                count(in_cycle) >= n_ref ÷ 10 || continue
                blmean_cycle[c] = (median(bl_f[in_cycle]) - bl_ref) / σbl_ref
                blsigma_cycle[c] = median(σbl[in_cycle]) / σbl_ref
            end
        end

        # Run, save, and log a plot without aborting the processor on failure.
        function run_plot(make_plot::Function, plot_name::Symbol)
            try
                @process_step "$plot_name plot" begin
                    p = make_plot()
                    save_plot(p, l200, filekey, det, plot_name)
                end
                log_info_dict[plot_name] = log_nt((det, detector_status(chinfo_det.usability), detector_status(chinfo_det.psd_usability),
                                                   ProcessStatus(1), plot_name, ""))
                processed_dict[plot_name] = true
            catch e
                e isa ProcessStepError || rethrow()
                log_info_dict[plot_name] = log_nt((det, detector_status(chinfo_det.usability), detector_status(chinfo_det.psd_usability),
                                                   ProcessStatus(0), plot_name,
                                                   "$(truncate_error(e.exception))"))
                processed_dict[plot_name] = false
            end
        end

        heatmap_kwargs = (bins = 600, figsize = (900, 600), xlabel = "Time (s)", colormap = :viridis, colorbarlabel = "Counts")

        overview && @debug_plot begin
            run_plot(:stability_time_vs_bl) do
                LegendMakie.lhist(time_s, bl_f; heatmap_kwargs..., ylabel = "Baseline (ADC)",
                                  title = get_plottitle(filekey, det, "Time vs Baseline"))
            end
        end

        overview && @debug_plot begin
            run_plot(:stability_time_vs_blsigma) do
                LegendMakie.lhist(time_s, σbl; heatmap_kwargs..., ylabel = "Baseline σ (ADC)", ylims = (0.0, 1000.0),
                                  title = get_plottitle(filekey, det, "Time vs Baseline σ"))
            end
        end

        overview && @debug_plot begin
            run_plot(:stability_time_vs_e10410) do
                LegendMakie.lhist(time_s, e10410; heatmap_kwargs..., ylabel = "E_10410 (ADC)", ylims = (0.0, 1e5),
                                  title = get_plottitle(filekey, det, "Time vs E_10410"))
            end
        end

        overview && @debug_plot begin
            run_plot(:stability_e10410_hist) do
                LegendMakie.lhist(e10410; bins = 0:1000:6e5, figsize = (900, 400), xlabel = "E_10410 (ADC)", ylabel = "Counts",
                                  yscale = log10, title = get_plottitle(filekey, det, "E_10410 Distribution"))
            end
        end

        mask_trig = aux_trig .== true
        if any(mask_trig)
            overview && @debug_plot begin
                run_plot(:stability_time_vs_e10410_trig) do
                    LegendMakie.lhist(time_s[mask_trig], e10410[mask_trig]; heatmap_kwargs..., ylabel = "E_10410 (ADC)",
                                      title = get_plottitle(filekey, det, "Time vs E_10410 (Pulser-Triggered)"))
                end
            end
            overview && @debug_plot begin
                run_plot(:stability_pulser_rate) do
                    LegendMakie.lplot(rate(timestamp[mask_trig], smooth_window); figsize = (900, 400), ylabel = "Pulser rate (Hz)",
                                      title = get_plottitle(filekey, det, "Pulser Rate"))
                end
            end
        end

        # Pulser events with a second trigger in the trace read low in every channel and would pull the window means down.
        mask_gain = isfinite.(puls_e) .&& mask_trig .&& single_pulse
        if data_cleaning && count(mask_gain) > n_ref
            # The detector relative to the pulser channel, so that a change of the pulser amplitude cancels.
            t_gain = timestamp[mask_gain]
            det_rel = relative(TimeEvolution(t_gain, e10410[mask_gain]), n_ref)
            puls_rel = relative(TimeEvolution(t_gain, puls_e[mask_gain]), n_ref)
            events = TimeEvolution(t_gain, (det_rel.values .- puls_rel.values) .* (Qbb / 100))
            edges = cycle_edges(events.time)
            gain = smooth(events, edges)
            n_events = smooth(events, edges, length).values
            ecal_det = get(ecal_pars, Symbol(det), PropDict())
            max_deviation = haskey(ecal_det, e_type) ? max_deviation_fwhm * mvalue(ustrip(u"keV", ecal_det[e_type].fwhm.qbb)) : NaN

            # A cycle mean of a few events scatters too much to be checked against the threshold.
            checked = n_events .>= n_ref ÷ 10
            for i in findall(checked)
                gain_cycle[searchsortedlast(cycle_starts, gain.time[i])] = mvalue(gain.values[i])
            end
            unstable = findall(checked .&& abs.(mvalue.(gain.values)) .> max_deviation)
            cycle_name(i) = cycle_names[searchsortedlast(cycle_starts, gain.time[i])]
            status, message = if isnan(max_deviation)
                ProcessStatus(1), "Not checked: no FWHM at Qbb of $e_type"
            elseif isempty(unstable)
                ProcessStatus(1), ""
            else
                # Only `on` detectors are flagged; the others keep the message without a warning.
                ifelse(chinfo_det.usability == :on, process_warning, ProcessStatus(1)),
                "Gain deviation beyond ±$(round(max_deviation; digits = 2)) keV in cycles $(join(cycle_name.(unstable), ", "))"
            end

            plot_gain_stability() = run_plot(:stability_gain_stability) do
                return plot_gain(events, gain, edges, "E_10410 − pulser", get_plottitle(filekey, det, "Gain Stability");
                                 threshold = max_deviation)
            end
            if status == process_warning
                plot_gain_stability()
            else
                @debug_plot plot_gain_stability()
            end
            all(checked) || (message *= "$(isempty(message) ? "" : "; ")Not checked, fewer than $(n_ref ÷ 10) pulser events: cycles " *
                                        join(cycle_name.(findall(.!checked)), ", "))
            status == process_warning && @warn "$det ($ch): $message"
            log_info_dict[:stability_gain_check] = log_nt((det, usability, psd_usability, status, :stability_gain_check, message))
        elseif data_cleaning
            @warn "Not enough pulser statistics for gain plot: $det"
        end

        return (processed = processed_dict, log = log_info_dict,
                overview = (gain = gain_cycle, blmean = blmean_cycle, blsigma = blsigma_cycle, pulser_acceptance, forced_acceptance))
    end

    result_stability = parallel(det_stability_plots, chinfo, log_nt; timeout = timeout, retry = false,
                                process_name = "$period-$run-process_stability_plots_phy")

    @info "Finished stability plot generation"

    # Overview and pulser-channel plots, made once on the main process and logged in the report.
    overview_log = NamedTuple{(:Channel, :Status, :Plot, :Error),Tuple{Symbol,ProcessStatus,Symbol,String}}[]
    function run_overview_plot(make_plot::Function, plot_name::Symbol, ch = :geds)
        status, message = try
            @process_step "$plot_name plot" begin
                save_plot(make_plot(), l200, filekey, ch, plot_name)
            end
            ProcessStatus(1), ""
        catch e
            e isa ProcessStepError || rethrow()
            ProcessStatus(0), truncate_error(e.exception)
        end
        return push!(overview_log, (Channel = Symbol(ch), Status = status, Plot = plot_name, Error = message))
    end

    # --- overview figures of all detectors (detector × DAQ cycle)
    rows = [first(x) => last(x).overview for x in result_stability if haskey(last(x), :overview)]
    if data_cleaning && !isempty(rows)
        rows = rows[detector_order(first.(rows))]
        strings = [first(r).detstring for r in rows]
        labels = [first(r).usability == :ac ? "$(first(r).detector) (ac)" : string(first(r).detector) for r in rows]
        detector_matrix(f) = permutedims(reduce(hcat, [f(last(r)) for r in rows]))
        step = cld(n_cycles, 15)
        cycle_axis = (xticks = (1:step:n_cycles, cycle_names[1:step:end]), xticklabelrotation = π / 4, xlabel = "DAQ cycle")

        run_overview_plot(:stability_gain_overview) do
            return plot_detector_heatmap(detector_matrix(o -> o.gain), labels, strings; cycle_axis..., colorrange = (-2, 2),
                                         colorbarlabel = "ΔE at Qββ, detector − pulser, mean per DAQ cycle (keV)",
                                         title = get_plottitle(filekey, :geds, "Gain Stability"))
        end
        run_overview_plot(:stability_blsigma_overview) do
            return plot_detector_heatmap(detector_matrix(o -> o.blsigma), labels, strings; cycle_axis..., colorrange = (0.8, 1.2),
                                         colorbarlabel = "Baseline σ / run median, median per DAQ cycle",
                                         title = get_plottitle(filekey, :geds, "Baseline σ"))
        end
        # Many detectors switch between two baseline levels, so the mean is no stability measure at the info level.
        @debug_plot run_overview_plot(:stability_blmean_overview) do
            return plot_detector_heatmap(detector_matrix(o -> o.blmean), labels, strings; cycle_axis..., colorrange = (-5, 5),
                                         colorbarlabel = "(Baseline − run median) / run median of baseline σ, median per DAQ cycle",
                                         title = get_plottitle(filekey, :geds, "Baseline"))
        end
        run_overview_plot(:stability_qc_acceptance) do
            x = eachindex(labels)
            fig = Makie.Figure(size = (1600, 700))
            ax = Makie.Axis(fig[1, 1]; title = get_plottitle(filekey, :geds, "QC Acceptance"), ylabel = "QC acceptance (%)",
                            xticks = (x, labels), xticklabelrotation = π / 2, xticklabelsize = 11, xgridvisible = false)
            string_lines = [i + 0.5 for i in 1:(length(labels) - 1) if strings[i] != strings[i+1]]
            isempty(string_lines) || Makie.vlines!(ax, string_lines; color = :grey60, linewidth = 1)
            pulser, forced = [last(r).pulser_acceptance for r in rows], [last(r).forced_acceptance for r in rows]
            Makie.scatter!(ax, x, pulser; label = "Pulser events")
            Makie.scatter!(ax, x, forced; marker = :rect, label = "Forced triggers")
            Makie.hlines!(ax, [min_qc_acceptance]; color = :red, linestyle = :dash, label = "Flag threshold")
            # room below the lowest value for the legend
            low = minimum(filter(isfinite, vcat(pulser, forced, min_qc_acceptance)))
            Makie.ylims!(ax, low - 0.5 * (100 - low), 100 + 0.05 * (100 - low))
            Makie.axislegend(ax; position = :lb)
            Makie.current_axis!(ax)
            LegendMakie.add_watermarks!(final = true)
            return fig
        end
    end

    # --- pulser channel: gain from its in-time pulser events (excludes pulses displaced by a second trigger), and rate
    data_cleaning && run_overview_plot(:stability_pulser_gain, det_puls) do
        puls = read_ldata((:timestamp, puls_e_type, :aux_trig, :aux_trig_intime), l200, DataTier(:jlaux), :phy, period, run, det_puls)
        puls_e = getproperty(puls, puls_e_type)
        mask = puls.aux_trig .&& puls.aux_trig_intime .&& isfinite.(puls_e) .&& isfinite.(puls.timestamp)
        count(mask) > n_ref || throw(ArgumentError("only $(count(mask)) in-time pulser events, need more than $n_ref"))
        rel = relative(TimeEvolution(puls.timestamp[mask], puls_e[mask]), n_ref)
        events = TimeEvolution(rel.time, rel.values .* (Qbb / 100))
        edges = cycle_edges(events.time)
        return plot_gain(events, smooth(events, edges), edges, "Pulser", get_plottitle(filekey, det_puls, "Pulser Gain Stability"))
    end
    pulser_livetime = Ref(NaN)
    data_cleaning && run_overview_plot(:stability_pulser_rate, det_puls) do
        puls = read_ldata((:timestamp, :aux_trig), l200, DataTier(:jlaux), :phy, period, run, det_puls)
        t = sort(ustrip.(puls.timestamp[puls.aux_trig .&& isfinite.(puls.timestamp)]))
        length(t) > 1 || throw(ArgumentError("only $(length(t)) pulser events"))
        pulser_livetime[] = length(t) * median(diff(t))
        bin = ustrip(u"s", smooth_window)
        edges = first(t):bin:(last(t) + bin)
        fig = Makie.Figure(size = (1000, 400))
        ax = Makie.Axis(fig[1, 1]; title = get_plottitle(filekey, det_puls, "Pulser Rate"), xlabel = "Time since run start (h)",
                        ylabel = "Pulser rate (Hz)")
        Makie.stairs!(ax, (edges[1:(end - 1)] .- first(t)) ./ 3600, fit(Histogram, t, edges).weights ./ bin; step = :post)
        Makie.current_axis!(ax)
        LegendMakie.add_watermarks!(final = true)
        return fig
    end

    report = lreport()
    lreport!(report, "# Main Log")
    lreport!(report,
             StructArray(var"Processor Status" = [master_status(processing_config, :process_stability_plots_phy, result_stability,
                                                                [nothing => (; log = row) for row in overview_log])]))
    lreport!(report, "Date of processing: $(utc_timestamp())")
    lreport!(report, "Total Processing time: $(canonicalize(now() - start_time))")
    lreport!(report, "# Metadata")
    lreport!(report, create_metadatatbl(filekey))
    lreport!(report, "# Results")
    lreport!(report, create_logtbl(result_stability))
    if data_cleaning
        lreport!(report, "# Overview and pulser channel")
        lreport!(report, StructArray(overview_log))
        lreport!(report, "Pulser livetime (pulser events × median spacing): $(round(pulser_livetime[]; digits = 0)) s")
    end

    @info "Write log report"
    write_report(get_rreportfilename(l200, filekey, :stability_plots_phy), report)
    @info report

    return flush(stdout)
end

register_processor!(process_stability_plots_phy; detector_selection = false)
