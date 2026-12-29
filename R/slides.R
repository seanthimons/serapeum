# R/slides.R
library(processx)

#' Check if Quarto CLI is installed
#' @return TRUE if quarto command exists, FALSE otherwise
check_quarto_installed <- function() {
  result <- tryCatch(
    {
      run("quarto", "--version", error_on_status = FALSE)
      TRUE
    },
    error = function(e) {
      FALSE
    }
  )
  result
}

#' Get Quarto version string
#' @return Version string like "1.4.550" or NULL if not installed
get_quarto_version <- function() {
  tryCatch(
    {
      result <- run("quarto", "--version", error_on_status = FALSE)
      if (result$status == 0) {
        trimws(result$stdout)
      } else {
        NULL
      }
    },
    error = function(e) {
      NULL
    }
  )
}

# Null coalescing operator (if not already defined)
`%||%` <- function(x, y) if (is.null(x)) y else x

#' Build prompt for slide generation
#' @param chunks Data frame with content, doc_name, page_number
#' @param options List with length, audience, citation_style, include_notes, custom_instructions
#' @param figures Optional data frame from db_get_slide_figures() with doc_name column added.
#'   When non-NULL, figure manifest and layout instructions are included in the prompt.
#' @return List with system and user prompt strings
build_slides_prompt <- function(chunks, options, con = NULL, figures = NULL) {
  # Default options
  length_val <- options$length %||% "medium"
  audience <- options$audience %||% "general"
  citation_style <- options$citation_style %||% "footnotes"
  include_notes <- options$include_notes %||% TRUE
  custom_instructions <- options$custom_instructions %||% ""

  # Map length to slide count
  slide_counts <- list(
    short = "5-8 slides",
    medium = "10-15 slides",
    long = "20+ slides"
  )
  slide_count <- slide_counts[[length_val]] %||% "10-15 slides"

  # Build context from chunks
  context_parts <- vapply(
    seq_len(nrow(chunks)),
    function(i) {
      doc_label <- if (!isTRUE(is.na(chunks$doc_name[i]))) chunks$doc_name[i] else "unknown"
      page_ref <- if (!isTRUE(is.na(chunks$page_number[i]))) {
        sprintf(", p.%d", chunks$page_number[i])
      } else {
        ""
      }
      sprintf("[%s%s]:\n%s", doc_label, page_ref, chunks$content[i])
    },
    character(1)
  )
  context <- paste(context_parts, collapse = "\n\n---\n\n")

  # System prompt — LLM generates slide CONTENT only, no YAML frontmatter
  system_prompt <- paste0(
    "You are an expert presentation designer. Generate Quarto RevealJS slide content.\n\n",
    "CRITICAL: Do NOT output YAML frontmatter (no --- block). Start directly with your first slide using ##.\n",
    "The app builds the YAML frontmatter separately.\n\n",
    "Quarto Syntax Reference:\n\n",
    "Footnotes (use inline syntax):\n",
    "  Correct: 'Machine learning improves accuracy.^[WHO AMR Report, 2024, p.12]'\n",
    "  WRONG - do NOT use these: '[^1]', '^1', '[1]'\n",
    "  The ^[text] syntax renders a numbered footnote at the bottom of the slide automatically.\n\n",
    "IMPORTANT: Always include the page number in footnotes when the source data includes page numbers.\n",
    "If no page number is available, use the chunk identifier from the source label.\n",
    "Every substantive claim on a slide MUST have a footnote citation.\n\n",
    "Speaker notes:\n",
    "  ::: {.notes}\n",
    "  Presenter notes go here.\n",
    "  :::\n\n",
    "Tables:\n",
    "  | Method | Accuracy |\n",
    "  |:-------|:--------:|\n",
    "  | CNN    | 95%      |\n\n",
    "Bullet lists (IMPORTANT — blank line required before first item):\n",
    "  Correct:\n",
    "    ## Slide Title\n\n",
    "    - First item\n",
    "    - Second item\n\n",
    "  WRONG (renders as inline text, not bullets):\n",
    "    ## Slide Title\n",
    "    - First item\n\n",
    "Content rules:\n",
    {
      content_rules <- if (!is.null(con)) {
        get_effective_prompt(con, "slides")
      } else {
        PROMPT_DEFAULTS[["slides"]]
      }
      content_rules
    },
    "\n",
    if (include_notes) "- Include speaker notes using ::: {.notes} blocks\n" else "",
    # Figure integration instructions (only when figures provided)
    if (!is.null(figures) && nrow(figures) > 0) {
      paste0(
        "\n\nFigure Integration:\n",
        "- Figures are listed in the user prompt with IDs, shapes, and a >>> Recommended layout.\n",
        "- Reference figures using: ![caption](uuid.png){attributes}\n",
        "- Use the bare UUID with .png extension. Do NOT add prefixes.\n",
        "- Do NOT reference figure IDs not in the Available Figures list.\n\n",
        "CRITICAL: Each figure has a '>>> Recommended:' line. You MUST follow it.\n\n",
        "LAYOUT PATTERNS:\n\n",
        "Pattern 1 — Hero Image Slide (figure IS the slide, title + image only):\n",
        "## Title\n\n",
        "![Caption](uuid.png){width=\"90%\" fig-align=\"center\"}\n\n",
        "::: {.notes}\n",
        "Explanation goes here, not on the slide.\n",
        ":::\n\n",
        "Pattern 2 — Two-Column (figure beside bullets, 50/50 split):\n",
        "## Title\n\n",
        ":::: {.columns}\n",
        "::: {.column width=\"50%\"}\n\n",
        "- Bullet point one\n",
        "- Bullet point two\n\n",
        ":::\n",
        "::: {.column width=\"50%\"}\n\n",
        "![Caption](uuid.png){width=\"100%\"}\n\n",
        ":::\n",
        "::::\n\n",
        "Pattern 3 — Height-Constrained Column (for tall/portrait figures):\n",
        "## Title\n\n",
        ":::: {.columns}\n",
        "::: {.column width=\"55%\"}\n\n",
        "- Bullet point one\n",
        "- Bullet point two\n\n",
        ":::\n",
        "::: {.column width=\"45%\"}\n\n",
        "![Caption](uuid.png){height=\"500px\"}\n\n",
        ":::\n",
        "::::\n\n",
        "Pattern 4 — Full-Width Below Heading (figure + bullets on same slide):\n",
        "## Title\n\n",
        "![Caption](uuid.png){width=\"85%\" fig-align=\"center\"}\n\n",
        "- Key takeaway one\n",
        "- Key takeaway two\n\n",
        "HARD RULES:\n",
        "- ALWAYS follow the >>> Recommended layout for each figure.\n",
        "- NEVER put wide or landscape figures inside a column layout.\n",
        "- NEVER use {width=\"90%\"} on portrait or tall figures — use {height=\"500px\"} in a column.\n",
        "- Vary your layouts across slides — do not repeat the same pattern for every figure.\n",
        "- Not every slide needs a figure. Only include figures that reinforce key points.\n",
        "- Use the figure's caption or description for the ![caption] alt text."
      )
    } else {
      ""
    }
  )

  # Citation instructions
  citation_instructions <- switch(
    citation_style,
    "footnotes" = "Use Quarto inline footnotes: add ^[source info] after ALL substantive claims (e.g., 'key finding.^[Author et al., 2023, p.5]'). Always include the page number from the source data. Do NOT use [^1] reference-style or bare ^1. Quarto renders these as numbered footnotes automatically.",
    "inline" = "Use inline parenthetical citations like (Author, Year, p.X) after ALL substantive claims. Always include the page number from the source data.",
    "notes_only" = "Put all citations in speaker notes only, keeping slides clean.",
    "none" = "Do not include citations.",
    "Use footnote-style citations."
  )

  # Build figure manifest section (if figures provided)
  figure_manifest <- build_figure_manifest(figures)
  figure_section <- if (!is.null(figure_manifest)) {
    paste0("\n\nAvailable figures:\n\n", figure_manifest)
  } else {
    ""
  }

  # User prompt
  user_prompt <- sprintf(
    "Create a presentation with %s for a %s audience.\n\n%s\n\n%sSource content:\n\n%s%s",
    slide_count,
    audience,
    citation_instructions,
    if (nchar(custom_instructions) > 0) paste0("Additional instructions: ", custom_instructions, "\n\n") else "",
    context,
    figure_section
  )

  list(system = system_prompt, user = user_prompt)
}

#' Build complete QMD frontmatter programmatically
#' @param title Presentation title
#' @param theme RevealJS theme name (default "default")
#' @return YAML frontmatter string including --- delimiters
build_qmd_frontmatter <- function(title, theme = "default", custom_scss = NULL) {
  # CSS for footnote sizing — smaller, positioned at bottom
  css_block <- paste0(
    "    css:\n",
    "      - |\n",
    "        .reveal .slides section aside {\n",
    "          font-size: 0.4em !important;\n",
    "          line-height: 1.2;\n",
    "          color: rgba(255, 255, 255, 0.6);\n",
    "        }\n",
    "        .reveal .slides section .footnotes {\n",
    "          font-size: 0.4em !important;\n",
    "          line-height: 1.2;\n",
    "        }\n",
    "        .reveal .slides section .footnote-ref {\n",
    "          font-size: 0.65em;\n",
    "          vertical-align: super;\n",
    "        }\n",
    "        .reveal .slides section sup {\n",
    "          font-size: 0.55em;\n",
    "        }\n"
  )

  theme_val <- if (is.null(theme) || theme == "default") "default" else theme

  theme_line <- if (!is.null(custom_scss)) {
    paste0("    theme: [", theme_val, ", ", basename(custom_scss), "]\n")
  } else {
    paste0("    theme: ", theme_val, "\n")
  }

  paste0(
    "---\n",
    "title: \"",
    gsub('"', '\\\\"', title),
    "\"\n",
    "format:\n",
    "  revealjs:\n",
    "    embed-resources: true\n",
    theme_line,
    "    smaller: true\n",
    "    reference-location: document\n",
    css_block,
    "---\n"
  )
}

#' Strip YAML frontmatter from QMD content if LLM included it despite instructions
#' @param qmd_content Raw QMD string from LLM
#' @return Slide content without YAML frontmatter, and extracted title if found
strip_llm_yaml <- function(qmd_content) {
  title <- NULL
  content <- qmd_content

  # Check if LLM included YAML despite instructions
  if (grepl("^---\\s*\\n", qmd_content)) {
    yaml_match <- regmatches(qmd_content, regexpr("(?s)^---\\n(.*?)\\n---", qmd_content, perl = TRUE))
    if (length(yaml_match) > 0 && nchar(yaml_match) > 0) {
      # Extract title if present
      title_match <- regmatches(yaml_match, regexpr('title:\\s*"?([^"\\n]+)"?', yaml_match, perl = TRUE))
      if (length(title_match) > 0 && nchar(title_match) > 0) {
        title <- sub('title:\\s*"?([^"\\n]+)"?', "\\1", title_match, perl = TRUE)
        title <- trimws(title)
      }
      # Remove the YAML block
      content <- sub("(?s)^---\\n.*?\\n---\\s*\\n?", "", qmd_content, perl = TRUE)
    }
  }

  list(content = trimws(content), title = title)
}


#' Render QMD file to HTML
#' @param qmd_path Path to .qmd file
#' @param timeout Timeout in seconds
#' @return List with path (on success) or error (on failure)
render_qmd_to_html <- function(qmd_path, timeout = 120) {
  if (!check_quarto_installed()) {
    return(list(path = NULL, error = "Quarto is not installed"))
  }

  output_path <- sub("\\.qmd$", ".html", qmd_path)

  # Run Quarto from the QMD's directory so embed-resources resolves
  # relative image paths (e.g., figure PNGs staged alongside the QMD)
  result <- tryCatch(
    {
      processx::run(
        "quarto",
        c("render", qmd_path, "--to", "html"),
        wd = dirname(qmd_path),
        timeout = timeout,
        error_on_status = FALSE
      )
    },
    error = function(e) {
      return(list(status = -1, stderr = e$message))
    }
  )

  if (result$status != 0) {
    return(list(path = NULL, error = paste("Render failed:", result$stderr)))
  }

  if (!file.exists(output_path)) {
    return(list(path = NULL, error = "Output file not created"))
  }

  list(path = output_path, error = NULL)
}

#' Render QMD file to PDF
#' @param qmd_path Path to .qmd file
#' @param timeout Timeout in seconds
#' @return List with path (on success) or error (on failure)
render_qmd_to_pdf <- function(qmd_path, timeout = 180) {
  if (!check_quarto_installed()) {
    return(list(path = NULL, error = "Quarto is not installed"))
  }

  output_path <- sub("\\.qmd$", ".pdf", qmd_path)

  # Run Quarto from the QMD's directory for consistent resource resolution
  result <- tryCatch(
    {
      processx::run(
        "quarto",
        c("render", qmd_path, "--to", "pdf"),
        wd = dirname(qmd_path),
        timeout = timeout,
        error_on_status = FALSE
      )
    },
    error = function(e) {
      return(list(status = -1, stderr = e$message))
    }
  )

  if (result$status != 0) {
    return(list(path = NULL, error = paste("PDF render failed:", result$stderr)))
  }

  if (!file.exists(output_path)) {
    return(list(path = NULL, error = "PDF file not created"))
  }

  list(path = output_path, error = NULL)
}

#' Generate slides from document chunks
#' @param api_key OpenRouter API key
#' @param model Model ID to use
#' @param chunks Data frame with content, doc_name, page_number
#' @param options List with length, audience, citation_style, include_notes, theme, custom_instructions
#' @param notebook_name Name of notebook (for title)
#' @param con Optional database connection for cost logging (default NULL)
#' @param session_id Optional Shiny session ID for cost logging (default NULL)
#' @param figures Optional data frame from db_get_slide_figures() with doc_name column.
#'   When non-NULL, figure manifest is included in prompt and PNGs are staged for Quarto.
#' @return List with qmd (content string), qmd_path (temp file), or error
generate_slides <- function(
  provider,
  model,
  chunks,
  options,
  notebook_name = "Presentation",
  con = NULL,
  session_id = NULL,
  figures = NULL
) {
  # Build prompt (with optional figure manifest and DB-stored prompt overrides)
  prompt <- build_slides_prompt(chunks, options, con = con, figures = figures)

  # Call LLM
  messages <- format_chat_messages(prompt$system, prompt$user)

  qmd_content <- tryCatch(
    {
      result <- provider_chat_completion(provider, model, messages)

      # Log cost if con and session_id provided
      if (!is.null(con) && !is.null(session_id) && !is.null(result$usage)) {
        cost <- estimate_cost(model, result$usage$prompt_tokens %||% 0, result$usage$completion_tokens %||% 0)
        log_cost(
          con,
          "slide_generation",
          model,
          result$usage$prompt_tokens %||% 0,
          result$usage$completion_tokens %||% 0,
          result$usage$total_tokens %||% 0,
          cost,
          session_id,
          duration_ms = result$duration_ms
        )
      }

      result$content
    },
    error = function(e) {
      return(list(qmd = NULL, error = paste("LLM error:", e$message)))
    }
  )

  if (is.list(qmd_content) && !is.null(qmd_content$error)) {
    return(qmd_content)
  }

  # Clean up response - remove markdown code fences if present
  qmd_content <- gsub("^```(qmd|markdown|yaml)?\\n?", "", qmd_content)
  qmd_content <- gsub("\\n?```$", "", qmd_content)
  qmd_content <- trimws(qmd_content)

  # Strip any YAML the LLM included despite instructions, extract title if present
  stripped <- strip_llm_yaml(qmd_content)
  slide_content <- stripped$content
  llm_title <- stripped$title

  # Build YAML frontmatter programmatically (no regex injection)
  title <- llm_title %||% notebook_name
  theme <- options$theme %||% "default"
  custom_scss <- options$custom_scss

  # Copy custom .scss to tempdir and resolve to absolute path for Quarto
  if (!is.null(custom_scss)) {
    scss_dest <- file.path(tempdir(), basename(custom_scss))
    if (!file.copy(custom_scss, scss_dest, overwrite = TRUE)) {
      warning("Failed to copy custom .scss file: ", custom_scss)
      custom_scss <- NULL
    } else {
      custom_scss <- normalizePath(scss_dest, winslash = "/", mustWork = FALSE)
    }
  }

  frontmatter <- build_qmd_frontmatter(title, theme, custom_scss)

  # Combine: clean YAML + LLM slide content
  qmd_content <- paste0(frontmatter, "\n", slide_content)

  # Validate the assembled QMD
  validation <- validate_qmd_yaml(qmd_content)

  # Save to temp file
  qmd_path <- file.path(tempdir(), paste0(gsub("[^a-zA-Z0-9]", "-", notebook_name), "-slides.qmd"))

  writeLines(qmd_content, qmd_path)

  # Post-process figures: fix missing .png extensions, inject layout attrs,
  # then inline as base64 data URIs for self-contained output.
  if (!is.null(figures) && nrow(figures) > 0) {
    qmd_content <- normalize_figure_refs(qmd_content, figures$id)
    qmd_content <- post_process_figure_layouts(qmd_content, figures)
    qmd_content <- inline_figure_data_uris(qmd_content, figures)
    writeLines(qmd_content, qmd_path)
  }

  list(qmd = qmd_content, qmd_path = qmd_path, error = NULL, validation = validation)
}

#' Validate YAML frontmatter in QMD content
#' @param qmd_content Raw QMD string
#' @return List with valid (logical), errors (character vector), parsed (list or NULL)
validate_qmd_yaml <- function(qmd_content) {
  # Extract YAML frontmatter between --- delimiters
  # Use (?s) flag so . matches newlines for non-greedy match
  # Allow empty content between delimiters (---\n---) for empty detection
  yaml_match <- regmatches(qmd_content, regexpr("(?s)^---\n(.*?)(\n---|\n?---)", qmd_content, perl = TRUE))

  if (length(yaml_match) == 0 || nchar(yaml_match) == 0) {
    return(list(
      valid = FALSE,
      errors = "No YAML frontmatter found (missing --- delimiters)",
      parsed = NULL
    ))
  }

  # Extract just the YAML content between delimiters
  yaml_text <- sub("^---\n", "", yaml_match)
  yaml_text <- sub("\n?---$", "", yaml_text)

  # Check for empty frontmatter
  if (nchar(trimws(yaml_text)) == 0) {
    return(list(
      valid = FALSE,
      errors = "Empty YAML frontmatter",
      parsed = NULL
    ))
  }

  # Parse with yaml package
  tryCatch(
    {
      parsed <- yaml::yaml.load(yaml_text)
      list(valid = TRUE, errors = character(0), parsed = parsed)
    },
    error = function(e) {
      list(valid = FALSE, errors = e$message, parsed = NULL)
    }
  )
}

#' Build prompt for targeted slide healing
#' @param previous_qmd Previous QMD content to fix
#' @param errors Character vector of validation/render errors
#' @param instructions User's healing instructions
#' @return List with system and user prompt strings
build_healing_prompt <- function(previous_qmd, errors, instructions) {
  system_prompt <- paste0(
    "You are an expert Quarto presentation fixer. You receive a broken or imperfect .qmd file ",
    "and specific instructions on what to fix. Make targeted changes while preserving the parts that work.\n\n",
    "CRITICAL rules for the YAML frontmatter:\n",
    "- Preserve the existing YAML frontmatter structure (title, format, theme, css) exactly as-is\n",
    "- Do NOT change theme, css, or format options unless specifically asked to\n",
    "- Do NOT remove or simplify the YAML — keep every field that exists\n\n",
    "Quarto Syntax Reference:\n\n",
    "Footnotes (use inline syntax):\n",
    "  Correct: 'Key finding.^[Author et al., 2023, p.5]'\n",
    "  WRONG - do NOT use these: '[^1]', '^1', '[1]'\n",
    "  The ^[text] syntax renders a numbered footnote at the bottom of the slide automatically.\n",
    "When fixing citations, ensure page numbers from the source data are preserved in footnotes.\n\n",
    "Speaker notes:\n",
    "  ::: {.notes}\n",
    "  Presenter notes go here.\n",
    "  :::\n\n",
    "Tables:\n",
    "  | Method | Accuracy |\n",
    "  |:-------|:--------:|\n",
    "  | CNN    | 95%      |\n\n",
    "Output ONLY the complete fixed .qmd content. No explanations, no code fences.\n",
    "Ensure YAML frontmatter is valid (proper --- delimiters, correct indentation with spaces)."
  )

  error_section <- if (length(errors) > 0 && nchar(paste(errors, collapse = "")) > 0) {
    paste0("\n\nValidation errors found:\n", paste(errors, collapse = "\n"))
  } else {
    ""
  }

  user_prompt <- sprintf(
    "Here is the current .qmd file:\n\n```\n%s\n```\n%s\n\nUser instructions: %s\n\nFix the issues and return the complete corrected .qmd file.",
    previous_qmd,
    error_section,
    instructions
  )

  list(system = system_prompt, user = user_prompt)
}

#' Heal slides using LLM with targeted instructions
#' @param api_key OpenRouter API key
#' @param model Model ID to use
#' @param previous_qmd Previous QMD content to fix
#' @param errors Character vector of validation/render errors
#' @param instructions User's healing instructions
#' @param con Optional database connection for cost logging
#' @param session_id Optional Shiny session ID for cost logging
#' @return List with qmd (content string), qmd_path (temp file), or error
heal_slides <- function(provider, model, previous_qmd, errors, instructions, con = NULL, session_id = NULL) {
  # Build healing prompt
  prompt <- build_healing_prompt(previous_qmd, errors, instructions)

  # Call LLM
  messages <- format_chat_messages(prompt$system, prompt$user)

  qmd_content <- tryCatch(
    {
      result <- provider_chat_completion(provider, model, messages)

      # Log cost if con and session_id provided
      if (!is.null(con) && !is.null(session_id) && !is.null(result$usage)) {
        cost <- estimate_cost(model, result$usage$prompt_tokens %||% 0, result$usage$completion_tokens %||% 0)
        log_cost(
          con,
          "slide_healing",
          model,
          result$usage$prompt_tokens %||% 0,
          result$usage$completion_tokens %||% 0,
          result$usage$total_tokens %||% 0,
          cost,
          session_id,
          duration_ms = result$duration_ms
        )
      }

      result$content
    },
    error = function(e) {
      return(list(qmd = NULL, error = paste("LLM error:", e$message)))
    }
  )

  if (is.list(qmd_content) && !is.null(qmd_content$error)) {
    return(qmd_content)
  }

  # Clean up response - remove markdown code fences if present
  qmd_content <- gsub("^```(qmd|markdown|yaml)?\\n?", "", qmd_content)
  qmd_content <- gsub("\\n?```$", "", qmd_content)
  qmd_content <- trimws(qmd_content)

  # Save to temp file
  qmd_path <- file.path(tempdir(), "healed-slides.qmd")
  writeLines(qmd_content, qmd_path)

  list(qmd = qmd_content, qmd_path = qmd_path, error = NULL)
}

#' Build fallback QMD template from source chunks
#' @param chunks Data frame with content, doc_name, page_number
#' @param notebook_name Name of notebook (for title)
#' @return QMD content string
build_fallback_qmd <- function(chunks, notebook_name = "Presentation") {
  # Extract unique document names for section headers
  sections <- unique(chunks$doc_name)

  # Build minimal valid QMD
  qmd <- paste0(
    "---\n",
    "title: \"",
    notebook_name,
    "\"\n",
    "format:\n",
    "  revealjs:\n",
    "    theme: default\n",
    "---\n\n",
    "## Overview\n\n",
    "- Presentation generated from ",
    length(sections),
    " source document(s)\n\n"
  )

  # Add section slides from document names
  for (doc in sections) {
    doc_chunks <- chunks[chunks$doc_name == doc, ]
    doc_label <- tools::file_path_sans_ext(doc)
    qmd <- paste0(qmd, "## ", doc_label, "\n\n")
    # Extract first line of first chunk as a summary point
    first_content <- trimws(strsplit(doc_chunks$content[1], "\n")[[1]][1])
    if (nchar(first_content) > 0) {
      qmd <- paste0(qmd, "- ", substr(first_content, 1, 100), "\n\n")
    }
  }

  qmd
}

#' Get context-aware healing chip labels
#' @param errors Character vector of validation/render errors
#' @param is_success Logical - TRUE if generation was successful
#' @return Character vector of chip labels
get_healing_chips <- function(errors, is_success) {
  if (is_success) {
    # Cosmetic chips for successful generation
    return(c("Fewer bullet points", "Make text bigger", "Add more detail", "Shorten content", "Simplify slides"))
  }

  # Start with error-specific chips
  chips <- character(0)

  errors_text <- paste(errors, collapse = " ")
  if (grepl("YAML|parse|syntax", errors_text, ignore.case = TRUE)) {
    chips <- c(chips, "Fix YAML syntax")
  }
  if (grepl("CSS|style|format", errors_text, ignore.case = TRUE)) {
    chips <- c(chips, "Fix CSS formatting")
  }
  if (grepl("render|quarto", errors_text, ignore.case = TRUE)) {
    chips <- c(chips, "Fix Quarto formatting")
  }

  # Append baseline chips
  chips <- c(chips, "Simplify slides", "Fewer bullet points")

  chips
}

# ============================================================================
# Figure Integration for Slides
# ============================================================================

#' Classify figure aspect ratio for slide layout guidance
#' @param width Image width in pixels
#' @param height Image height in pixels
#' @return Character: "wide", "landscape", "square", "portrait", or "tall"
classify_aspect_ratio <- function(width, height) {
  if (is.na(width) || is.na(height) || height == 0) {
    return("square")
  }
  ratio <- width / height
  if (ratio > 1.8) {
    "wide"
  } else if (ratio >= 1.2) {
    "landscape"
  } else if (ratio >= 0.8) {
    "square"
  } else if (ratio >= 0.6) {
    "portrait"
  } else {
    "tall"
  }
}

#' Extract summary line from llm_description
#' @param description Full LLM description (summary + details separated by double newline)
#' @return First paragraph only, or empty string if NULL/NA
extract_description_summary <- function(description) {
  if (is.null(description) || is.na(description) || nchar(trimws(description)) == 0) {
    return("")
  }
  parts <- strsplit(description, "\n\n", fixed = TRUE)[[1]]
  trimws(parts[1])
}

#' Recommend a layout pattern based on aspect class and presentation hint
#' @param aspect_class Character from classify_aspect_ratio()
#' @param hint Character: "hero", "supporting", "reference", or NULL
#' @return Character string like "Pattern 1 (hero slide)" with instruction
recommend_layout <- function(aspect_class, hint = NULL) {
  hint <- hint %||% "supporting"

  # Reference figures should always be skipped

  if (hint == "reference") {
    return("SKIP — do not embed this figure")
  }

  # Hero hint overrides shape-based defaults
  if (hint == "hero") {
    return("Pattern 1 (hero slide — figure IS the slide, no bullets)")
  }

  # Shape-based recommendations for "supporting" hint
  switch(
    aspect_class,
    "wide" = "Pattern 1 or 4 (full-width — do NOT put in a column)",
    "landscape" = "Pattern 4 (full-width below heading with bullets underneath)",
    "square" = "Pattern 2 (two-column — figure beside bullet points)",
    "portrait" = "Pattern 3 (height-constrained in column — use {height=\"500px\"})",
    "tall" = "Pattern 3 (height-constrained in column — use {height=\"400px\"})",
    "Pattern 2 (two-column)"
  )
}

#' Build a figure manifest string for the slide generation LLM
#' @param figures Data frame from db_get_slide_figures() with added doc_name column
#' @param max_figures Maximum figures to include in manifest (default 15)
#' @return Formatted manifest string, or NULL if no figures
build_figure_manifest <- function(figures, max_figures = 15L) {
  if (is.null(figures) || nrow(figures) == 0) {
    return(NULL)
  }

  # Truncate if too many figures
  if (nrow(figures) > max_figures) {
    figures <- figures[seq_len(max_figures), , drop = FALSE]
  }

  entries <- vapply(
    seq_len(nrow(figures)),
    function(i) {
      fig <- figures[i, ]
      aspect_class <- classify_aspect_ratio(fig$width, fig$height)
      summary <- extract_description_summary(fig$llm_description)

      # Build manifest entry
      header <- sprintf(
        '[ID: %s | "%s" from %s, p.%d | %s (%dx%d)]',
        fig$id,
        fig$figure_label %||% "Untitled",
        fig$doc_name %||% "unknown",
        fig$page_number,
        aspect_class,
        if (is.na(fig$width)) 0L else fig$width,
        if (is.na(fig$height)) 0L else fig$height
      )

      parts <- header
      # Add presentation hint (hero/supporting/reference) if available
      hint <- if (
        "presentation_hint" %in%
          names(fig) &&
          !is.null(fig$presentation_hint) &&
          !is.na(fig$presentation_hint) &&
          nchar(fig$presentation_hint) > 0
      ) {
        fig$presentation_hint
      } else {
        NULL
      }
      if (!is.null(hint)) {
        parts <- paste0(parts, "\nHint: ", hint)
      }
      # Add recommended layout based on shape + hint
      layout_rec <- recommend_layout(aspect_class, hint)
      parts <- paste0(parts, "\n>>> Recommended: ", layout_rec)
      if (!is.null(fig$image_type) && !is.na(fig$image_type) && nchar(fig$image_type) > 0) {
        parts <- paste0(parts, "\nType: ", fig$image_type)
      }
      if (!is.null(fig$extracted_caption) && !is.na(fig$extracted_caption) && nchar(fig$extracted_caption) > 0) {
        parts <- paste0(parts, "\nCaption: \"", fig$extracted_caption, "\"")
      }
      if (nchar(summary) > 0) {
        parts <- paste0(parts, "\nDescription: ", summary)
      }
      parts
    },
    character(1)
  )

  paste(entries, collapse = "\n\n---\n\n")
}

#' Normalize bare UUID figure references by adding .png extension
#'
#' LLMs sometimes emit ![caption](uuid) without the .png extension.
#' This function finds bare UUID references and adds the extension so that
#' inline_figure_data_uris() can match them.
#'
#' @param qmd_content QMD string
#' @param figure_ids Character vector of figure UUIDs to look for
#' @return Modified QMD content with .png extensions added where missing
normalize_figure_refs <- function(qmd_content, figure_ids) {
  if (length(figure_ids) == 0) {
    return(qmd_content)
  }

  for (fid in figure_ids) {
    # Match ](uuid) or ](uuid){ but NOT ](uuid.png)
    # Use a negative lookahead for .png
    pattern <- paste0("(\\]\\()", gsub("([\\-])", "\\\\\\1", fid), "(?!\\.png)(\\)|\\{)")
    replacement <- paste0("\\1", fid, ".png\\2")
    qmd_content <- gsub(pattern, replacement, qmd_content, perl = TRUE)
  }
  qmd_content
}

#' Post-process QMD to inject layout attributes for figures missing them
#'
#' When the LLM emits bare ![caption](uuid.png) without layout attributes,
#' this function adds appropriate {width/height} based on the figure's
#' aspect ratio class.
#'
#' @param qmd_content QMD string
#' @param figures Data frame with id, width, height columns
#' @return Modified QMD content with layout attributes injected
post_process_figure_layouts <- function(qmd_content, figures) {
  if (is.null(figures) || nrow(figures) == 0) {
    return(qmd_content)
  }

  for (i in seq_len(nrow(figures))) {
    fig_id <- figures$id[i]
    ref <- paste0(fig_id, ".png")

    # Skip if not referenced
    if (!grepl(ref, qmd_content, fixed = TRUE)) {
      next
    }

    aspect <- classify_aspect_ratio(figures$width[i], figures$height[i])

    # Check if this reference already has {attributes}
    ref_escaped <- gsub("([\\-\\.])", "\\\\\\1", ref)
    attr_pattern <- paste0(ref_escaped, "\\)\\{")
    has_attrs <- grepl(attr_pattern, qmd_content, perl = TRUE)

    if (has_attrs) {
      # For portrait/tall figures: fix width-based attrs → height-based
      # LLMs often use {width="100%"} which causes overflow on tall images
      if (aspect %in% c("portrait", "tall")) {
        height_val <- if (aspect == "portrait") '500px' else '400px'
        # Replace {width="..."} with {height="..."} for this figure
        fix_pattern <- paste0("(", ref_escaped, "\\))\\{width=\"[^\"]*\"[^}]*\\}")
        if (grepl(fix_pattern, qmd_content, perl = TRUE)) {
          replacement <- paste0('\\1{height="', height_val, '"}')
          qmd_content <- gsub(fix_pattern, replacement, qmd_content, perl = TRUE)
        }
      }
      next
    }

    # No attributes — inject based on aspect class
    attrs <- switch(
      aspect,
      "wide" = '{width="90%" fig-align="center"}',
      "landscape" = '{width="85%" fig-align="center"}',
      "square" = '{width="100%"}',
      "portrait" = '{height="500px"}',
      "tall" = '{height="400px"}',
      '{width="85%"}'
    )

    # Replace ](uuid.png) with ](uuid.png){attrs}
    qmd_content <- gsub(
      paste0("(", ref_escaped, "\\))"),
      paste0("\\1", attrs),
      qmd_content,
      perl = TRUE
    )
  }
  qmd_content
}

#' Replace figure filename references with base64 data URIs in QMD content
#' @param qmd_content QMD string with image references like (uuid.png)
#' @param figures Data frame with id and file_path columns
#' @return Modified QMD content with data URIs inlined
inline_figure_data_uris <- function(qmd_content, figures) {
  if (is.null(figures) || nrow(figures) == 0) {
    return(qmd_content)
  }

  for (i in seq_len(nrow(figures))) {
    fig_id <- figures$id[i]
    src_path <- figures$file_path[i]
    ref_pattern <- paste0(fig_id, ".png")

    # Skip if this figure isn't referenced in the QMD
    if (!grepl(ref_pattern, qmd_content, fixed = TRUE)) {
      next
    }

    if (!file.exists(src_path)) {
      warning(sprintf("Figure file missing, cannot inline: %s", src_path))
      next
    }

    raw_data <- readBin(src_path, "raw", file.info(src_path)$size)
    b64 <- base64enc::base64encode(raw_data)
    data_uri <- paste0("data:image/png;base64,", b64)
    qmd_content <- gsub(ref_pattern, data_uri, qmd_content, fixed = TRUE)
  }
  qmd_content
}

#' Stage figure PNG files to a directory for Quarto rendering
#' @param figures Data frame with id and file_path columns
#' @param qmd_dir Target directory (where the .qmd file lives)
#' @return Named character vector: figure_id -> staged filename. Missing files are skipped with a warning.
stage_figures_for_quarto <- function(figures, qmd_dir) {
  if (is.null(figures) || nrow(figures) == 0) {
    return(character(0))
  }

  staged <- character(0)
  for (i in seq_len(nrow(figures))) {
    fig_id <- figures$id[i]
    src_path <- figures$file_path[i]
    dest_name <- paste0(fig_id, ".png")
    dest_path <- file.path(qmd_dir, dest_name)

    if (!file.exists(src_path)) {
      warning(sprintf("Figure file missing, skipping: %s", src_path))
      next
    }

    file.copy(src_path, dest_path, overwrite = TRUE)
    staged[fig_id] <- dest_name
  }
  staged
}
