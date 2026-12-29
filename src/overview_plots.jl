# This file is a part of JuLeAna.jl, licensed under the MIT License (MIT).

"""
    STABILITY_PLOT_GROUPS

The plot groups of [`process_stability_plots_phy`](@ref) and [`p_process_stability_plots_phy`](@ref), selected by their
keyword `plot_groups`: `:data_cleaning` (data quality of the `phy` runs: gain, baseline, QC acceptance, pulser), from the
`jldsp`, `jlqcs` and `jlaux` tiers, with the FWHM of the energy calibration only as the gain threshold, and
`:partitioning` (stability of the calibration over the `cal` runs of a partition: FEP position, FWHM, PSD survival
fractions, A/E), from the calibration parameters, without reading a tier.
"""
const STABILITY_PLOT_GROUPS = [:data_cleaning, :partitioning]

"""
    STABILITY_CAL_PROCESSORS

The processors whose parameters the `:partitioning` plots of [`p_process_stability_plots_phy`](@ref) show.
"""
const STABILITY_CAL_PROCESSORS = (:process_energy_calibration_cal, :process_aoe_calibration_cut_cal, :process_psd_efficiencies_cal,
                                  :p_process_psd_efficiencies_cal)

"""
    plot_detector_heatmap(values::AbstractMatrix, detectors::AbstractVector, strings::AbstractVector; xticks,
                          xlabel::AbstractString, colorrange, colorbarlabel::AbstractString, title::AbstractString,
                          colormap = :RdBu, xseparators = Float64[], borders = nothing, ac = nothing, xticklabelrotation = 0.0,
                          top_xticks = nothing)

Overview figure of `values[i, j]`, detector `detectors[i]` (top to bottom in the given order) in x bin `j`: a heatmap
clipped to `colorrange`, grey where the value is not finite, light lines between detectors of different `strings` and
at the x positions `xseparators`, and, if `borders` is given, a short black bar in row `i` at each x position in
`borders[i]` (e.g. where the detector's partition changes), and, if the `Bool` matrix `ac` is given, a dot in each cell
where it is `true` (the detector has usability `ac` in that x bin), with a legend below. With `top_xticks` (positions and
labels, as `xticks`), a second x axis on top labels groups of x bins, e.g. the halves of two matrices side by side. The figure has its own axis, so
it does not depend on the current axis that other steps may change.
"""
function plot_detector_heatmap(values::AbstractMatrix, detectors::AbstractVector, strings::AbstractVector; xticks,
                               xlabel::AbstractString, colorrange, colorbarlabel::AbstractString, title::AbstractString,
                               colormap = :RdBu, xseparators = Float64[], borders = nothing, ac = nothing, xticklabelrotation = 0.0,
                               top_xticks = nothing)
    nd, nx = size(values)
    fig = Makie.Figure(size = (1600, 16nd + 300))
    # with a top axis the title goes there, above its tick labels
    ax = Makie.Axis(fig[1, 1]; title = isnothing(top_xticks) ? title : "", xlabel, xticks, xticklabelrotation,
                    yticks = (1:nd, string.(detectors)), yticklabelsize = 11,
                    xgridvisible = false, ygridvisible = false)
    cmap = Makie.to_colormap(colormap)
    hm = Makie.heatmap!(ax, 0.5:1:(nx + 0.5), 0.5:1:(nd + 0.5), permutedims(values); colormap, colorrange, nan_color = :grey85,
                        lowclip = first(cmap), highclip = last(cmap))
    string_lines = [i + 0.5 for i in 1:(nd - 1) if strings[i] != strings[i+1]]
    isempty(string_lines) || Makie.hlines!(ax, string_lines; color = :grey60, linewidth = 1)
    isempty(xseparators) || Makie.vlines!(ax, xseparators; color = :grey60, linewidth = 1)
    if !isnothing(borders)
        segments = [Makie.Point2f(x, i - 0.45) => Makie.Point2f(x, i + 0.45) for (i, xs) in enumerate(borders) for x in xs]
        isempty(segments) || Makie.linesegments!(ax, segments; color = :black, linewidth = 3)
    end
    Makie.xlims!(ax, 0.5, nx + 0.5)
    Makie.ylims!(ax, nd + 0.5, 0.5)
    if !isnothing(top_xticks)
        ax_top = Makie.Axis(fig[1, 1]; title, xaxisposition = :top, xticks = top_xticks, xticksvisible = false, xgridvisible = false,
                            ygridvisible = false)
        Makie.hidespines!(ax_top)
        Makie.hideydecorations!(ax_top)
        Makie.xlims!(ax_top, 0.5, nx + 0.5)
    end
    Makie.Colorbar(fig[2, 1], hm; label = colorbarlabel, vertical = false, flipaxis = false)
    if !isnothing(ac) && any(ac)
        Makie.scatter!(ax, [Makie.Point2f(j, i) for i in 1:nd, j in 1:nx if ac[i, j]]; color = :black, markersize = 6,
                       label = "Usability ac")
        Makie.Legend(fig[3, 1], ax; orientation = :horizontal, framevisible = false)
    end
    Makie.current_axis!(ax)
    LegendMakie.add_watermarks!(final = true)
    return fig
end

"""
    THRESHOLD_COLORMAP

Colormap for a value in units of its warning threshold, colour range `(-3, 3)`: blue (negative) through pale to green
(positive) within ±1, red beyond it (red below, orange-red above), darker with the distance.
"""
const THRESHOLD_COLORMAP = vcat(Makie.resample_cmap(["#67000d", "#fc9272"], 100),
                                Makie.resample_cmap(["#2166ac", "#e0f3f8", "#1a9850"], 100),
                                Makie.resample_cmap(["#fd8d3c", "#800026"], 100))

"""
    plot_detector_lines(values::AbstractMatrix, detectors::AbstractVector, strings::AbstractVector; xticks,
                        xlabel::AbstractString, ylabel::AbstractString, title::AbstractString, limits = Float64[],
                        limitlabel = "Flag limit", ylims = nothing, borders = nothing, ac = nothing, xticklabelrotation = 0.0)

Overview figure with one panel per string (legend titled with the string) and one line with markers per detector through
`values[i, :]` (detector `detectors[i]`, x positions `1:size(values, 2)`). A non-finite value leaves a gap; the line of
detector `i` also breaks at each x position in `borders[i]` (e.g. where its partition changes). Dashed red lines mark the
y values `limits`. With `ylims`, all panels share that range and values outside it are drawn as triangles just inside the
edge. With the `Bool` matrix `ac`, a black dot marks each point where it is `true` (usability `ac`).
"""
function plot_detector_lines(values::AbstractMatrix, detectors::AbstractVector, strings::AbstractVector; xticks, xlabel::AbstractString,
                             ylabel::AbstractString, title::AbstractString, limits = Float64[], limitlabel = "Flag limit", ylims = nothing,
                             borders = nothing, ac = nothing, xticklabelrotation = 0.0)
    nx = size(values, 2)
    string_ids = unique(strings)
    nrows = cld(length(string_ids), 2)
    fig = Makie.Figure(size = (2000, 320nrows + 200), figure_padding = (60, 21, 21, 45))
    colors = Makie.to_colormap(:tab10)
    markers = (:circle, :rect, :diamond)
    axes = map(enumerate(string_ids)) do (k, s)
        # x tick labels only in the bottom row (the x axes are linked)
        bottom = fld1(k, 2) == nrows
        ax = Makie.Axis(fig[fld1(k, 2), 2mod1(k, 2)-1]; ylabel, xticks, xticklabelrotation, title = k == 1 ? title : "",
                        xlabel = bottom ? xlabel : "", xticklabelsvisible = bottom, xgridvisible = false)
        isnothing(ylims) || Makie.ylims!(ax, ylims...)
        isempty(limits) || Makie.hlines!(ax, limits; color = :red, linestyle = :dash, label = limitlabel)
        for (n, i) in enumerate(findall(==(s), strings))
            color, marker = colors[mod1(n, 10)], markers[fld1(n, 10)]
            y = float.(values[i, :])
            # values outside ylims are drawn 3 % inside the edge, where their triangle is not clipped
            low, high = isnothing(ylims) ? (-Inf, Inf) : ylims
            pad = isnothing(ylims) ? 0.0 : 0.03 * (high - low)
            y_shown = ifelse.(y .> high, high - pad, ifelse.(y .< low, low + pad, y))
            cuts = isnothing(borders) ? Float64[] : borders[i]
            order = sortperm(vcat(1:nx, cuts))
            Makie.scatterlines!(ax, vcat(1:nx, cuts)[order], vcat(y_shown, fill(NaN, length(cuts)))[order]; color, marker, markersize = 7,
                                label = string(detectors[i]))
            for (out, edge, m) in ((y .> high, high - pad, :utriangle), (y .< low, low + pad, :dtriangle))
                any(out) && Makie.scatter!(ax, findall(out), fill(edge, count(out)); color, marker = m, markersize = 14)
            end
            marked = isnothing(ac) ? falses(nx) : ac[i, :] .&& isfinite.(y)
            any(marked) && Makie.scatter!(ax, findall(marked), y_shown[marked]; color = :black, markersize = 5, label = "Usability ac")
        end
        Makie.xlims!(ax, 0.5, nx + 0.5)
        Makie.Legend(fig[fld1(k, 2), 2mod1(k, 2)], ax, "String $s"; unique = true, framevisible = false, labelsize = 11, rowgap = 0,
                     tellheight = false)
        return ax
    end
    Makie.linkxaxes!(axes...)
    Makie.current_axis!(axes[min(2, end)])
    LegendMakie.add_watermarks!(final = true, position = "outer top")
    return fig
end

"""
    heatmap_edges(x::AbstractVector{<:Real}, ylims::Tuple{Real,Real}; n_bins = 600)

Bin edges for a heatmap of a quantity against `x`: `n_bins` bins over the range of `x` and over `ylims`, or `(n_x, n_y)`
bins. Binning only the shown range keeps its resolution however far outliers reach; values outside `ylims` are not filled.
"""
function heatmap_edges(x::AbstractVector{<:Real}, ylims::Tuple{Real,Real}; n_bins::Union{Integer,NTuple{2,Integer}} = 600)
    n_x, n_y = n_bins isa Integer ? (n_bins, n_bins) : n_bins
    lo, hi = extrema(x)
    # The last bin is open at the top: move its edge past the largest value, also when all values are equal.
    x_edges = range(lo, lo + max(hi - lo, 1) * (1 + 1e-6); length = n_x + 1)
    return (x_edges, range(ylims...; length = n_y + 1))
end

"""
    pulser_heatmap_ylims(e::AbstractVector{<:Real}; p::Real = 0.005, min_rel_width::Real = 0.002)

Range of a pulser energy axis: the `p` to `1 - p` quantiles of `e` (at least `min_rel_width` of the median apart), so that
a few pile-up pulser events far off the pulser line do not set the range, while several pulser settings or a gain step
that each hold more than a fraction `p` of the events stay inside. Each side is padded by half the quantile width for a
single pulser line, by at most 5 % of the median when several settings spread the events, and by at least 5 % of the width.
"""
function pulser_heatmap_ylims(e::AbstractVector{<:Real}; p::Real = 0.005, min_rel_width::Real = 0.002)
    lo, hi = quantile(e, (p, 1 - p))
    width = max(hi - lo, min_rel_width * abs(median(e)))
    pad = max(width / 20, min(width / 2, abs(median(e)) / 20))
    return (lo - pad, hi + pad)
end

"""
    cycle_edges(cycle_starts::AbstractVector{DateTime}, time::AbstractVector{DateTime})

Window edges per DAQ cycle for the sorted event times `time`: each window runs from its cycle start (`cycle_starts`,
sorted) to just after the last event of the cycle, so that a data gap after a cycle stays empty.
"""
function cycle_edges(cycle_starts::AbstractVector{DateTime}, time::AbstractVector{DateTime})
    cycle = searchsortedlast.(Ref(cycle_starts), time)
    return sort(unique(vcat(cycle_starts, time[searchsortedlast.(Ref(cycle), unique(cycle))] .+ Millisecond(1))))
end

"""
    pulser_relative_gain(time, e_det, e_puls, n_ref::Integer, Qbb::Real; setting_edges = nothing)

The gain of a detector relative to the pulser channel per pulser event: the detector energy `e_det` minus the pulser
channel's `e_puls`, each relative to its mean over the first `n_ref` events, in keV at `Qbb`, as a `TimeEvolution` over
the sorted `time`. Returns it with the start times of the pulser settings after the first.

Without `setting_edges` all events share one reference. With the window edges `setting_edges` (e.g. from
[`cycle_edges`](@ref)), each window with at least `n_ref ÷ 10` events whose median `e_puls` differs by more than 1 % from
the window that started the current pulser setting starts a new setting, with its own reference (its first `n_ref`
events, or all of them if it has fewer): the detector and the pulser channel do not change by the same fraction when the
pulser amplitude is changed.
"""
function pulser_relative_gain(time::AbstractVector, e_det::AbstractVector, e_puls::AbstractVector, n_ref::Integer, Qbb::Real;
                              setting_edges = nothing)
    t = TimeEvolution(time, e_det).time
    starts = [firstindex(t)]
    if !isnothing(setting_edges)
        reference = NaN
        for (a, b) in zip(setting_edges[begin:(end - 1)], setting_edges[(begin + 1):end])
            idxs = searchsortedfirst(t, a):(searchsortedfirst(t, b) - 1)
            length(idxs) >= n_ref ÷ 10 || continue
            level = median(view(e_puls, idxs))
            if isnan(reference)
                reference = level
            elseif abs(level / reference - 1) > 0.01
                push!(starts, first(idxs))
                reference = level
            end
        end
    end
    values = mapreduce(vcat, starts, vcat(starts[(begin + 1):end] .- 1, lastindex(t))) do first_event, last_event
        r = first_event:last_event
        det_rel = relative(TimeEvolution(t[r], e_det[r]), min(n_ref, length(r)))
        puls_rel = relative(TimeEvolution(t[r], e_puls[r]), min(n_ref, length(r)))
        return (det_rel.values .- puls_rel.values) .* (Qbb / 100)
    end
    return TimeEvolution(t, values), t[starts[(begin + 1):end]]
end

"""
    plot_gain_events(events::TimeEvolution, gain::TimeEvolution, edges; label, title, threshold = NaN,
                     threshold_label = "", figsize = (1000, 450))

Gain figure: a 2D histogram of the single events `events` (ΔE in keV, −12 to 12 keV in 0.5 keV bins) in the time windows
between `edges`, behind their window means `gain` (markers labelled `label`, joined by a line that breaks where no event
comes for more than 10 minutes), and the band ±`threshold` (keV) labelled `threshold_label` unless `threshold` is `NaN`.
The caller adds the time ticks and the legend.
"""
function plot_gain_events(events::TimeEvolution, gain::TimeEvolution, edges; label, title, threshold = NaN, threshold_label = "",
                          figsize = (1000, 450))
    gaps = findall(diff(events.time) .> Dates.Minute(10))
    gap_times = events.time[gaps] .+ (events.time[gaps .+ 1] .- events.time[gaps]) .÷ 2
    order = sortperm(vcat(gain.time, gap_times))
    gain = TimeEvolution(vcat(gain.time, gap_times)[order], vcat(gain.values, fill(oftype(first(gain.values), NaN), length(gaps)))[order])
    p = LegendMakie.lplot(gain; figsize, plot = Makie.scatterlines!, markersize = 6, color = :cyan, label, uncertainty_style = :none,
                          ylabel = "ΔE (keV)", ylims = (-12, 12), title)
    ax = Makie.content(p[1, 1])
    time_edges = Makie.convert_dim_value.(Ref(ax), 1, edges)
    e_edges = -12:0.5:12
    hist = fit(Histogram, (Makie.convert_dim_value.(Ref(ax), 1, events.time), events.values), (time_edges, e_edges))
    hm = Makie.heatmap!(ax.scene, time_edges, e_edges, replace(float.(hist.weights), 0 => NaN); colormap = Makie.Reverse(:magma),
                        dim_conversions = Makie.DimConversions())
    Makie.translate!(hm, 0, 0, -2)
    Makie.Colorbar(p[1, 2], hm; label = "Pulser events")
    isnan(threshold) || Makie.hlines!(ax, [-threshold, threshold]; color = :blue, label = threshold_label)
    return p
end

"""
    rate_in_data(times, all_times, Δt)

Rate in Hz of the sorted `times` (unitful unix times) over windows of width `Δt` (unitful) that lie inside the data:
`all_times` (sorted, e.g. every event of the detector) is split into blocks where no event comes for more than `Δt / 2`
(between runs, or DAQ cycles with a gap), and each block is covered by consecutive whole windows from its first event.
Returns a `TimeEvolution` with a sample at each window center (Poisson uncertainty) and a `NaN` after each block, so that
a plot leaves a gap between blocks; a window inside a block without any of `times` keeps its zero rate.
"""
function rate_in_data(times::AbstractVector, all_times::AbstractVector, Δt)
    t = TimeEvolution(times, times).time
    t_all = TimeEvolution(all_times, all_times).time
    width = Dates.Millisecond(round(Int, ustrip(u"ms", Δt)))
    breaks = findall(diff(t_all) .> width ÷ 2)
    centers, counts = DateTime[], Float64[]
    for (first_event, last_event) in zip(vcat(firstindex(t_all), breaks .+ 1), vcat(breaks, lastindex(t_all)))
        starts = t_all[first_event]:width:(t_all[last_event] - width)
        isempty(starts) && continue
        append!(centers, starts .+ width ÷ 2, [t_all[last_event] + Dates.Millisecond(1)])
        append!(counts, [searchsortedfirst(t, s + width) - searchsortedfirst(t, s) for s in starts], [NaN])
    end
    return TimeEvolution(centers, uconvert.(u"Hz", Measurements.measurement.(counts, sqrt.(counts)) ./ Δt))
end

"""
    stability_by_period(stability_config)::Bool

Whether [`p_process_stability_plots_phy`](@ref) takes all runs of the period as one group (`group_by: period` in the
`stability_plots` section `stability_config` of the QC config) instead of the partitions (`partition`, the default).
"""
function stability_by_period(stability_config)
    group_by = get(stability_config, :group_by, "partition")
    group_by in ("partition", "period") ||
        throw(ArgumentError("stability_plots.group_by \"$group_by\" in the QC config: only partition and period exist"))
    return group_by == "period"
end

# Names of the detectors with output in the first `jlqcs` file of a `phy` run; none if a file of the run's `jldsp`, `jlqcs`
# or `jlaux` tier is missing or if every filekey of the run is ignored when it is read.
function detectors_with_output(l200::LegendData, period::DataPeriod, run::DataRun)
    filekeys = run_filekeys(l200, period, run, :phy)
    all(in(bad_filekeys(l200)), filekeys) && return String[]
    all(isfile(l200.tier[tier, fk]) for fk in filekeys, tier in (:jldsp, :jlqcs, :jlaux)) || return String[]
    return lh5open(data -> stored_detectors(data, "jlqcs"), l200.tier[:jlqcs, first(filekeys)])
end

"""
    detector_order(chinfo_rows)

Permutation that orders channel-info rows by string and position, the detector order of the overview figures.
"""
detector_order(chinfo_rows) = sortperm([(row.detstring, row.position) for row in chinfo_rows])

"""
    stability_cal_parameters(processing_config, l200::LegendData, period::DataPeriod, rinfo_cal, stability_config)

Values of the period overview of [`p_process_stability_plots_phy`](@ref) per detector (rows, ordered by string and
position, the detectors of its `detectors` selection in any run) and `cal` run (columns, the rows of
`rinfo_cal`): usability, cal partition, the Tl-208 FEP position (ADC) and FWHM at `Qbb` (keV) of `e_type`, the DEP and
SEP survival-fraction pulls (run − partition) / σ run, and the A/E μ and σ at `Qbb` on the A/E scale before the per-run
normalization (the run calibration divides A/E by that run's mode, which would hide a drift between runs), with their
uncertainties from the fit parameters and their covariance (`NaN` where these are not stored as for the LegendSpecFits
functions `f_aoe_mu` and `f_aoe_sigma`). A missing parameter gives `NaN` (`missing` for usability and partition), with a
warning where the configuration does not fit. `stability_config` is the `stability_plots` section of the QC config; the
returned `settings` hold its optional keys with their defaults. `without_values` lists per cell the
[`STABILITY_CAL_PROCESSORS`](@ref) that should have given values but did not: only for usability `on` and a detector in
the `detectors` selection of the processor, for the PSD survival fractions also in that of the A/E calibration, and for
their partition values only in a run that belongs to a cal partition of the detector. A processor outside the selected
pipeline (see [`JuLeAna.pipeline_processors`](@ref)) should give none. With [`stability_by_period`](@ref), the partition of
every cell is `period` and no partition values are read. Each run's `rpars.psd` and `rpars.aoe` are read once, each
detector-partition file of `ppars.psd` once.
"""
function stability_cal_parameters(processing_config, l200::LegendData, period::DataPeriod, rinfo_cal, stability_config)
    haskey(stability_config, :e_type) || throw(ArgumentError("No stability_plots.e_type in the QC config"))
    e_type = Symbol(stability_config.e_type)
    Qbb = stability_config.Qbb
    settings = (aoe_type = Symbol(get(stability_config, :aoe_type, :aoe_mwa)), psd_cut = Symbol(get(stability_config, :psd_cut, :lq_ds)),
                max_fep_deviation_pct = get(stability_config, :max_fep_deviation_pct, 0.05),
                max_psd_pull = get(stability_config, :max_psd_pull, 3.0), max_aoe_drift = get(stability_config, :max_aoe_drift, 0.75))
    cells = Dict{Tuple{Symbol,Int},NamedTuple}()
    chinfo_rows = Dict{Symbol,NamedTuple}()
    ppars_psd = Dict{Tuple{Symbol,String},PropDict}()
    by_period = stability_by_period(stability_config)
    in_pipeline = map(in(pipeline_processors(processing_config)), STABILITY_CAL_PROCESSORS)
    for (j, ri) in enumerate(rinfo_cal)
        filekey = ri.cal.startkey
        chinfo = channelinfo(l200, filekey; system = :geds) |> detector_filter(processing_config, :p_process_stability_plots_phy)
        psd_config = dataprod_config(l200).psd(filekey)
        aoe_classifier = "$(settings.aoe_type)_classifier"
        psd_keys = [k for (k, c) in psd_config.psd.default.psd_classifiers if first(c) == aoe_classifier]
        psd_key = length(psd_keys) == 1 ? only(psd_keys) : nothing
        isnothing(psd_key) &&
            @warn "PSD config of $filekey: $(length(psd_keys)) psd_classifiers entries with the A/E classifier $aoe_classifier, need one; no PSD pulls"
        ecal = PropDict(l200.par.rpars.ecal[period, ri.run])
        rpsd = PropDict(l200.par.rpars.psd[period, ri.run])
        raoe = PropDict(l200.par.rpars.aoe[period, ri.run])
        selected = map(p -> Set(Symbol.(detector_filter(processing_config, p)(chinfo).detector)), STABILITY_CAL_PROCESSORS)
        for c in chinfo
            det = Symbol(c.detector)
            chinfo_rows[det] = c

            fep = fwhm = NaN
            e = get(ecal, det, PropDict())
            if haskey(e, e_type)
                k = findfirst(peak -> abs(ustrip(u"keV", mvalue(peak)) - 2614.5) < 1, e[e_type].cal.peaks)
                isnothing(k) || (fep = mvalue(e[e_type].cal.μ[k]))
                fwhm = mvalue(ustrip(u"keV", e[e_type].fwhm.qbb))
            end

            run_psd = get(rpsd, det, PropDict())
            part_psd = if by_period || ismissing(c.partition)
                PropDict()
            else
                get!(ppars_psd, (det, string(c.partition))) do
                    file = joinpath(data_path(l200.par.ppars.psd), string(det), "$(c.partition).yaml")
                    return isfile(file) ? get(PropDict(readlprops(file)), det, PropDict()) : PropDict()
                end
            end
            function survival_fraction(psd, peak)
                !isnothing(psd_key) && haskey(psd, psd_key) &&
                haskey(get(psd[psd_key].peaks, settings.psd_cut, PropDict()), peak) || return NaN
                return ustrip(u"percent", psd[psd_key].peaks[settings.psd_cut][peak].sf)
            end
            peaks = (:Tl208DEP, :Tl208SEP)
            sf_run, sf_part = map(p -> survival_fraction(run_psd, p), peaks), map(p -> survival_fraction(part_psd, p), peaks)
            dep_pull, sep_pull = map(sf_run, sf_part) do sf_r, sf_p
                return Measurements.uncertainty(sf_r) > 0 ? (mvalue(sf_r) - mvalue(sf_p)) / Measurements.uncertainty(sf_r) : NaN
            end

            aoe_μ = aoe_σ = aoe_μ_err = aoe_σ_err = NaN
            a = get(raoe, det, PropDict())
            correction = haskey(a, settings.aoe_type) ? get(a[settings.aoe_type], :correction, PropDict()) : PropDict()
            # The run's normalization is stored only in the classifier expression "((<A/E> / <norm>) - (<μ>) ) / (<σ>)".
            m = haskey(correction, :func) ? match(r"^\(\((.+) / ([-+0-9.eE]+)\) - ", correction.func) : nothing
            haskey(correction, :func) && isnothing(m) &&
                @warn "$det in $(ri.run): no A/E normalization in the $(settings.aoe_type) correction function; no A/E values"
            if !isnothing(m) && haskey(correction, :μ_compton) && haskey(correction, :σ_compton)
                # The stored functions of the Compton-band fit, evaluated at Qbb in the energy variable of the A/E config.
                aoe_config_det = merge(psd_config.aoe.default, get(psd_config.aoe, det, PropDict()))
                at_qbb = NamedTuple{(Symbol(aoe_config_det.e_type),)}((Qbb * u"keV",))
                aoe_norm = parse(Float64, m[2])
                aoe_μ = aoe_norm * ustrip(NoUnits, ljl_propfunc(correction.μ_compton.func)(at_qbb))
                aoe_σ = aoe_norm * ustrip(NoUnits, ljl_propfunc(correction.σ_compton.func)(at_qbb))
                # gradients of the LegendSpecFits fit functions f_aoe_mu (p1 + p2 E) and f_aoe_sigma (sqrt(p1² + p2²/E²))
                aoe_μ_err = aoe_norm * compton_fit_uncertainty(correction.μ_compton, (p, E) -> (1.0, E), Qbb)
                aoe_σ_err = aoe_norm * compton_fit_uncertainty(correction.σ_compton,
                                                               (p, E) -> (s = sqrt(p[1]^2 + p[2]^2 / E^2); (p[1] / s, p[2] / (E^2 * s))), Qbb)
            end

            # in the order of STABILITY_CAL_PROCESSORS
            has_values = (isfinite(fep) && isfinite(fwhm), isfinite(aoe_μ) && isfinite(aoe_σ),
                          all(sf -> isfinite(mvalue(sf)) && Measurements.uncertainty(sf) > 0, sf_run), all(isfinite ∘ mvalue, sf_part))
            in_ecal, in_aoe, in_psd, in_ppsd = map(s -> c.usability == :on && det in s, selected)
            expected = in_pipeline .&& (in_ecal, in_aoe, in_psd && in_aoe, in_ppsd && in_aoe && !by_period && !ismissing(c.partition))
            without_values = Symbol[STABILITY_CAL_PROCESSORS[k] for k in eachindex(expected) if expected[k] && !has_values[k]]
            cells[(det, j)] = (; c.usability, partition = by_period ? period : c.partition, fep, fwhm, dep_pull, sep_pull, aoe_μ, aoe_σ,
                               aoe_μ_err, aoe_σ_err, without_values)
        end
    end
    dets = collect(keys(chinfo_rows))
    dets = dets[detector_order([chinfo_rows[d] for d in dets])]
    cell_matrix(field, default) = [haskey(cells, (d, j)) ? getproperty(cells[(d, j)], field) : default
                                   for d in dets, j in eachindex(rinfo_cal)]
    return (; dets, strings = [chinfo_rows[d].detstring for d in dets], runs = [ri.run for ri in rinfo_cal],
            usability = cell_matrix(:usability, missing), partition = cell_matrix(:partition, missing), fep = cell_matrix(:fep, NaN),
            fwhm = cell_matrix(:fwhm, NaN), dep_pull = cell_matrix(:dep_pull, NaN), sep_pull = cell_matrix(:sep_pull, NaN),
            aoe_μ = cell_matrix(:aoe_μ, NaN), aoe_σ = cell_matrix(:aoe_σ, NaN), aoe_μ_err = cell_matrix(:aoe_μ_err, NaN),
            aoe_σ_err = cell_matrix(:aoe_σ_err, NaN), without_values = cell_matrix(:without_values, Symbol[]), settings)
end

# Uncertainty at `Qbb` (keV) of a stored two-parameter Compton-band fit with the gradient `gradient(par, E)` of its
# function (`par` and `gof.covmat` in keV-based units), propagated with the covariance (slope and intercept of μ are
# strongly correlated). `NaN` if the fit has no 2×2 covariance or another number of parameters.
function compton_fit_uncertainty(compton_fit, gradient, Qbb)
    haskey(compton_fit, :par) && haskey(get(compton_fit, :gof, PropDict()), :covmat) && length(compton_fit.par) == 2 || return NaN
    grad = gradient(mvalue.(ustrip.(compton_fit.par)), Qbb)
    cov = compton_fit.gof.covmat
    # older productions store it as a string
    length(cov) == 2 && all(row -> row isa AbstractVector && length(row) == 2, cov) || return NaN
    return sqrt(sum(grad[k] * cov[k][l] * grad[l] for k in 1:2, l in 1:2))
end
