#' About Module UI
#' @param id Module ID
mod_about_ui <- function(id) {
  ns <- NS(id)

  card(
    fill = FALSE,
    class = "border-0",
    card_body(
      fillable = FALSE,
      class = "py-4",

      # Header
      div(
        class = "text-center mb-4",
        icon_book_open(class = "fa-3x text-primary mb-3"),
        h2("About Serapeum"),
        p(class = "lead text-muted", "A local-first, self-hosted research assistant inspired by NotebookLM")
      ),

      hr(class = "my-4"),

      # Main content in columns
      layout_columns(
        col_widths = c(6, 6),

        # Left column - Built With
        div(
          style = "overflow-wrap: break-word;",
          h4(icon_wrench(), " Built With"),
          div(
            class = "d-flex flex-wrap gap-2 mb-4",
            span(class = "badge bg-primary fs-6", "R"),
            span(class = "badge bg-primary fs-6", "Shiny"),
            span(class = "badge bg-primary fs-6", "bslib"),
            span(class = "badge bg-primary fs-6", "DuckDB")
          ),

          h5(class = "mt-4", "Core Technologies"),
          tags$ul(
            class = "list-unstyled",
            tags$li(
              class = "mb-2",
              icon_database(class = "text-primary me-2"),
              tags$strong("DuckDB"),
              " - Embedded analytical database with vector search"
            ),
            tags$li(
              class = "mb-2",
              icon_robot(class = "text-primary me-2"),
              tags$strong("OpenRouter"),
              " - Unified API for multiple LLM providers"
            ),
            tags$li(
              class = "mb-2",
              icon_search(class = "text-primary me-2"),
              tags$strong("OpenAlex"),
              " - Free academic paper search API (240M+ works)"
            ),
            tags$li(
              class = "mb-2",
              icon_file_pdf(class = "text-danger me-2"),
              tags$strong("pdftools"),
              " - PDF text extraction"
            )
          )
        ),

        # Right column - Key Packages
        div(
          style = "overflow-wrap: break-word;",
          h4(icon_box(), " Key Packages"),
          div(
            class = "row g-2",

            # Package badges with links
            div(
              class = "col-6",
              tags$a(
                href = "https://shiny.posit.co/",
                target = "_blank",
                class = "text-decoration-none",
                div(
                  class = "p-2 border rounded d-flex align-items-center gap-2 hover-bg-light",
                  style = "min-height: 50px; overflow: hidden;",
                  tags$img(
                    src = "https://raw.githubusercontent.com/rstudio/shiny/main/man/figures/logo.png",
                    height = "30",
                    alt = "shiny",
                    style = "max-width: 50px; object-fit: contain;",
                    onerror = "this.style.display='none'"
                  ),
                  span(class = "text-truncate", "shiny")
                )
              )
            ),
            div(
              class = "col-6",
              tags$a(
                href = "https://rstudio.github.io/bslib/",
                target = "_blank",
                class = "text-decoration-none",
                div(
                  class = "p-2 border rounded d-flex align-items-center gap-2 hover-bg-light",
                  style = "min-height: 50px; overflow: hidden;",
                  tags$img(
                    src = "https://raw.githubusercontent.com/rstudio/bslib/main/man/figures/logo.png",
                    height = "30",
                    alt = "bslib",
                    style = "max-width: 50px; object-fit: contain;",
                    onerror = "this.style.display='none'"
                  ),
                  span(class = "text-truncate", "bslib")
                )
              )
            ),
            div(
              class = "col-6",
              tags$a(
                href = "https://duckdb.org/docs/api/r.html",
                target = "_blank",
                class = "text-decoration-none",
                div(
                  class = "p-2 border rounded d-flex align-items-center gap-2 hover-bg-light",
                  style = "min-height: 50px; overflow: hidden;",
                  tags$img(
                    src = "https://duckdb.org/images/logo-dl/DuckDB_Logo-horizontal.png",
                    height = "30",
                    alt = "duckdb",
                    style = "max-width: 80px; object-fit: contain;",
                    onerror = "this.style.display='none'"
                  ),
                  span(class = "text-truncate", "duckdb")
                )
              )
            ),
            div(
              class = "col-6",
              tags$a(
                href = "https://docs.ropensci.org/pdftools/",
                target = "_blank",
                class = "text-decoration-none",
                div(
                  class = "p-2 border rounded d-flex align-items-center gap-2 hover-bg-light",
                  style = "min-height: 50px; overflow: hidden;",
                  tags$img(
                    src = "https://docs.ropensci.org/pdftools/logo.png",
                    height = "30",
                    alt = "pdftools",
                    style = "max-width: 50px; object-fit: contain;",
                    onerror = "this.style.display='none'"
                  ),
                  span(class = "text-truncate", "pdftools")
                )
              )
            ),
            div(
              class = "col-6",
              tags$a(
                href = "https://httr2.r-lib.org/",
                target = "_blank",
                class = "text-decoration-none",
                div(
                  class = "p-2 border rounded d-flex align-items-center gap-2 hover-bg-light",
                  style = "min-height: 50px; overflow: hidden;",
                  tags$img(
                    src = "https://raw.githubusercontent.com/r-lib/httr2/main/man/figures/logo.png",
                    height = "30",
                    alt = "httr2",
                    style = "max-width: 50px; object-fit: contain;",
                    onerror = "this.style.display='none'"
                  ),
                  span(class = "text-truncate", "httr2")
                )
              )
            ),
            div(
              class = "col-6",
              tags$a(
                href = "https://www.tidyverse.org/",
                target = "_blank",
                class = "text-decoration-none",
                div(
                  class = "p-2 border rounded d-flex align-items-center gap-2 hover-bg-light",
                  style = "min-height: 50px; overflow: hidden;",
                  tags$img(
                    src = "https://raw.githubusercontent.com/tidyverse/tidyverse/main/man/figures/logo.png",
                    height = "30",
                    alt = "tidyverse",
                    style = "max-width: 50px; object-fit: contain;",
                    onerror = "this.style.display='none'"
                  ),
                  span(class = "text-truncate", "tidyverse")
                )
              )
            )
          )
        )
      ),

      hr(class = "my-4"),

      # What's New
      h4(class = "text-center mb-3", icon_star(), " What's New"),
      div(
        class = "mx-auto",
        style = "max-width: 700px;",
        h6(paste0("v", SERAPEUM_VERSION, " \u2014 UX Polish & Onboarding")),
        tags$ul(
          tags$li("Reworked welcome experience with guided workflow"),
          tags$li("Progress feedback for synthesis operations"),
          tags$li("Editable LLM prompts for power users"),
          tags$li("Verbose OpenAlex API logging toggle"),
          tags$li("Version tracking and What's New section")
        ),
        tags$details(
          tags$summary(class = "text-muted small mb-2", "Previous versions"),
          h6("v11.0 \u2014 Citation Network Refinements"),
          tags$ul(
            tags$li("Year filter slider/histogram alignment fix"),
            tags$li("Community-aware edge weighting for cluster separation"),
            tags$li("Timeline heatmap visualization")
          ),
          h6("v10.0 \u2014 Theming & Synthesis Presets"),
          tags$ul(
            tags$li("Global color theme for buttons and UI"),
            tags$li("Methodology Extractor and Gap Analysis presets"),
            tags$li("Citation audit bug fixes")
          ),
          h6("v9.0 \u2014 Network Graph Improvements"),
          tags$ul(
            tags$li("Tooltip overflow and dark mode fixes"),
            tags$li("Year filter corrections"),
            tags$li("Trim to influential papers feature"),
            tags$li("Physics toggle and rotation fixes")
          )
        )
      ),

      hr(class = "my-4"),

      # Credits and Links
      layout_columns(
        col_widths = c(4, 4, 4),

        # Source
        div(
          class = "text-center",
          icon_github(class = "fa-2x mb-2"),
          h5("Source Code"),
          tags$a(
            href = "https://github.com/seanthimons/serapeum",
            target = "_blank",
            class = "btn btn-outline-secondary",
            icon_github(),
            " View on GitHub"
          )
        ),

        # Inspiration
        div(
          class = "text-center",
          icon_lightbulb(class = "fa-2x mb-2 text-warning"),
          h5("Inspiration"),
          p(class = "text-muted small mb-1", "Inspired by"),
          tags$a(
            href = "https://notebooklm.google.com/",
            target = "_blank",
            "NotebookLM"
          )
        ),

        # Data Sources
        div(
          class = "text-center",
          icon_database(class = "fa-2x mb-2 text-info"),
          h5("Data Sources"),
          p(class = "small mb-0", tags$a(href = "https://openalex.org/", target = "_blank", "OpenAlex"), " for papers"),
          p(class = "small mb-0", tags$a(href = "https://openrouter.ai/", target = "_blank", "OpenRouter"), " for LLMs")
        )
      ),

      hr(class = "my-4"),

      # Disclaimer
      div(
        class = "alert alert-warning",
        h5(class = "alert-heading", icon_warning(), " Important Disclaimer"),
        p(class = "mb-2", tags$strong("Serapeum is a research tool powered by AI language models.")),
        tags$ul(
          class = "small mb-0",
          tags$li(
            tags$strong("Not an Oracle:"),
            " AI-generated responses may contain errors, hallucinations, or inaccuracies. Always verify important information from primary sources."
          ),
          tags$li(
            tags$strong("Not Professional Advice:"),
            " This tool is not a substitute for professional, medical, legal, financial, or other expert advice."
          ),
          tags$li(
            tags$strong("Makes Mistakes:"),
            " AI models can misinterpret documents, generate plausible-sounding but incorrect answers, and miss important context."
          ),
          tags$li(
            tags$strong("Not a Flotation Device:"),
            " Use at your own risk. The authors and contributors assume no liability for decisions made based on AI-generated content."
          ),
          tags$li(
            tags$strong("Research Tool Only:"),
            " Intended for exploratory research and learning. Critical decisions should be based on careful review of original sources."
          )
        )
      ),

      hr(class = "my-4"),

      # Footer with naming
      div(
        class = "text-center text-muted",
        p(
          tags$em("Named after the "),
          tags$a(
            href = "https://en.wikipedia.org/wiki/Serapeum_of_Alexandria",
            target = "_blank",
            "Serapeum of Alexandria"
          ),
          tags$em(", the daughter library of the ancient Library of Alexandria.")
        ),
        p(class = "small", "MIT License")
      )
    )
  )
}

#' About Module Server
#' @param id Module ID
mod_about_server <- function(id) {
  moduleServer(id, function(input, output, session) {
    # No server logic needed for about page
  })
}
