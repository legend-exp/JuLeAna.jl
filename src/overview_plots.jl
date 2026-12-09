# This file is a part of JuLeAna.jl, licensed under the MIT License (MIT).

"""
    STABILITY_PLOT_GROUPS

The plot groups of [`process_stability_plots_phy`](@ref) and [`p_process_stability_plots_phy`](@ref), selected by their
keyword `plot_groups`: `:data_cleaning` (run-wise data quality: gain, baseline noise, QC acceptance, pulser),
`:partitioning` (stability of the calibration over the runs of a partition: FEP position, PSD survival fractions, A/E)
and `:overview` (general detector performance without a check: FWHM, the per-detector raw quantities).
"""
const STABILITY_PLOT_GROUPS = [:data_cleaning, :partitioning, :overview]

"""
    plot_detector_heatmap(values::AbstractMatrix, detectors::AbstractVector, strings::AbstractVector; xticks,
                          xlabel::AbstractString, colorrange, colorbarlabel::AbstractString, title::AbstractString,
                          colormap = :RdBu, xseparators = Float64[], borders = nothing, ac = nothing, xticklabelrotation = 0.0)

Overview figure of `values[i, j]`, detector `detectors[i]` (top to bottom in the given order) in x bin `j`: a heatmap
clipped to `colorrange`, grey where the value is not finite, light lines between detectors of different `strings` and
at the x positions `xseparators`, and, if `borders` is given, a short black bar in row `i` at each x position in
`borders[i]` (e.g. where the detector's partition changes), and, if the `Bool` matrix `ac` is given, a dot in each cell
where it is `true` (the detector has usability `ac` in that x bin), with a legend below. The figure has its own axis, so
it does not depend on the current axis that other steps may change.
"""
function plot_detector_heatmap(values::AbstractMatrix, detectors::AbstractVector, strings::AbstractVector; xticks,
                               xlabel::AbstractString, colorrange, colorbarlabel::AbstractString, title::AbstractString,
                               colormap = :RdBu, xseparators = Float64[], borders = nothing, ac = nothing, xticklabelrotation = 0.0)
    nd, nx = size(values)
    fig = Makie.Figure(size = (1600, 16nd + 300))
    ax = Makie.Axis(fig[1, 1]; title, xlabel, xticks, xticklabelrotation, yticks = (1:nd, string.(detectors)), yticklabelsize = 11,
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
    detector_order(chinfo_rows)

Permutation that orders channel-info rows by string and position, the detector order of the overview figures.
"""
detector_order(chinfo_rows) = sortperm([(row.detstring, row.position) for row in chinfo_rows])

"""
    stability_cal_parameters(processing_config, l200::LegendData, period::DataPeriod, rinfo_cal, stability_config)

Values of the period overview of [`p_process_stability_plots_phy`](@ref) per detector (rows, ordered by string and
position, the detectors of its `detectors` selection in any run) and analysis `cal` run (columns, the rows of
`rinfo_cal`): usability, cal partition, the Tl-208 FEP position (ADC) and FWHM at `Qbb` (keV) of `e_type`, the DEP and
SEP survival-fraction pulls (run − partition) / σ run, and the A/E μ and σ at `Qbb` on the A/E scale before the per-run
normalization (the run calibration divides A/E by that run's mode, which would hide a drift between runs). A missing
parameter gives `NaN` (`missing` for usability and partition), with a warning where the configuration does not fit. `stability_config` is the `stability_plots` section of the QC config; the
returned `settings` hold its optional keys with their defaults. Each run's `rpars.psd` and `rpars.aoe` are read once,
each detector-partition file of `ppars.psd` once.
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
            part_psd = if ismissing(c.partition)
                PropDict()
            else
                get!(ppars_psd, (det, string(c.partition))) do
                    file = joinpath(data_path(l200.par.ppars.psd), string(det), "$(c.partition).yaml")
                    return isfile(file) ? get(PropDict(readlprops(file)), det, PropDict()) : PropDict()
                end
            end
            dep_pull, sep_pull = map((:Tl208DEP, :Tl208SEP)) do peak
                !isnothing(psd_key) && haskey(run_psd, psd_key) && haskey(part_psd, psd_key) || return NaN
                haskey(get(run_psd[psd_key].peaks, settings.psd_cut, PropDict()), peak) &&
                haskey(get(part_psd[psd_key].peaks, settings.psd_cut, PropDict()), peak) || return NaN
                sf_run = ustrip(u"percent", run_psd[psd_key].peaks[settings.psd_cut][peak].sf)
                sf_part = ustrip(u"percent", part_psd[psd_key].peaks[settings.psd_cut][peak].sf)
                return Measurements.uncertainty(sf_run) > 0 ? (mvalue(sf_run) - mvalue(sf_part)) / Measurements.uncertainty(sf_run) : NaN
            end

            aoe_μ = aoe_σ = NaN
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
            end
            cells[(det, j)] = (; c.usability, c.partition, fep, fwhm, dep_pull, sep_pull, aoe_μ, aoe_σ)
        end
    end
    dets = collect(keys(chinfo_rows))
    dets = dets[detector_order([chinfo_rows[d] for d in dets])]
    cell_matrix(field, default) = [haskey(cells, (d, j)) ? getproperty(cells[(d, j)], field) : default
                                   for d in dets, j in eachindex(rinfo_cal)]
    return (; dets, strings = [chinfo_rows[d].detstring for d in dets], runs = [ri.run for ri in rinfo_cal],
            usability = cell_matrix(:usability, missing), partition = cell_matrix(:partition, missing), fep = cell_matrix(:fep, NaN),
            fwhm = cell_matrix(:fwhm, NaN), dep_pull = cell_matrix(:dep_pull, NaN), sep_pull = cell_matrix(:sep_pull, NaN),
            aoe_μ = cell_matrix(:aoe_μ, NaN), aoe_σ = cell_matrix(:aoe_σ, NaN), settings)
end
