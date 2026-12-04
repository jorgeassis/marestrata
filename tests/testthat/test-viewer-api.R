test_that("viewer API download URLs match the viewer catalogue schema", {
  catalog <- fixture_catalog()
  climate <- catalog[catalog$variable == "sea_water_temperature" & catalog$predictor == "mean", , drop = FALSE]
  climate <- climate[climate$layer == "layer0" & climate$source_variable == "thetao", , drop = FALSE]
  geo <- catalog[grepl("slope", catalog$file, fixed = TRUE), , drop = FALSE]
  geo <- geo[1, , drop = FALSE]

  old_option <- getOption("marestrata.base_url")
  old_viewer <- getOption("marestrata.viewer_api")
  on.exit({
    options(marestrata.base_url = old_option, marestrata.viewer_api = old_viewer)
  }, add = TRUE)
  marestrata_source("https://www.marestrata.com")
  options(marestrata.viewer_api = TRUE)

  climate_url <- marestrata:::.viewer_download_url("https://www.marestrata.com", climate)
  expect_match(climate_url, "^https://www\\.marestrata\\.com/api/download\\?")
  expect_match(climate_url, "resolution=005")
  expect_match(climate_url, "periodType=decadal")
  expect_match(climate_url, "variable=thetao")
  expect_match(climate_url, "layer=layer0")
  expect_match(climate_url, "predictor=mean")

  geo_url <- marestrata:::.viewer_download_url("https://www.marestrata.com", geo)
  expect_match(geo_url, "variable=geomorphologic_features")
  expect_match(geo_url, "experiment=slope")
  expect_match(geo_url, "period=present")
  expect_match(geo_url, "model=none")
})