#' Ragnar Store Integration
#'
#' Manages the ragnar-powered vector store for semantic chunking and retrieval.
#' This provides VSS (vector similarity search) + BM25 hybrid retrieval.

# ---- Path and Metadata Helpers ----

#' Get deterministic ragnar store path for a notebook
#'
#' Constructs the file path for a notebook's isolated ragnar store without
#' requiring database lookups. This is a pure function for path construction.
#'
#' @param notebook_id The notebook ID (UUID)
#' @return Character path to the ragnar store database file
#' @examples
#' get_notebook_ragnar_path("48fb8820-fbc0-4e75-bf46-92c6dae1db0b")
#' # Returns: "data/ragnar/48fb8820-fbc0-4e75-bf46-92c6dae1db0b.duckdb"
get_notebook_ragnar_path <- function(notebook_id) {
  # Validate input
  if (is.null(notebook_id) || is.na(notebook_id) || nchar(trimws(notebook_id)) == 0) {
    stop("notebook_id must be a non-empty string")
  }

  file.path("data", "ragnar", paste0(notebook_id, ".duckdb"))
}

#' Encode origin metadata into pipe-delimited format
#'
#' Encodes section hint, DOI, and source type into the origin field for storage
#' in ragnar chunks. Uses human-readable pipe-delimited format with key=value pairs.
#'
#' @param base_origin The base origin identifier (e.g., "paper.pdf#page=5")
#' @param section_hint Section classification ("general", "methods", "conclusion", etc.)
#' @param doi Document DOI (optional, omitted if NULL)
#' @param source_type Source type identifier (default: "pdf")
#' @return Character string in format: base_origin|section=...|doi=...|type=...
#' @examples
#' encode_origin_metadata("paper.pdf#page=5", "conclusion", "10.1234/abc", "pdf")
#' # Returns: "paper.pdf#page=5|section=conclusion|doi=10.1234/abc|type=pdf"
encode_origin_metadata <- function(
  base_origin,
  section_hint = "general",
  doi = NULL,
  source_type = "pdf",
  source_id = NULL,
  chunk_index = NULL,
  page_number = NULL,
  page_range = NULL
) {
  # Validate required fields
  if (is.null(section_hint) || is.na(section_hint) || nchar(trimws(section_hint)) == 0) {
    stop("section_hint must be a non-empty string")
  }
  if (is.null(source_type) || is.na(source_type) || nchar(trimws(source_type)) == 0) {
    stop("source_type must be a non-empty string")
  }

  # Build pipe-delimited string with key=value pairs
  parts <- c(
    base_origin,
    paste0("section=", section_hint),
    if (!is.null(doi) && !is.na(doi) && nchar(trimws(doi)) > 0) paste0("doi=", doi),
    paste0("type=", source_type),
    if (!is.null(source_id) && !is.na(source_id) && nchar(trimws(source_id)) > 0) paste0("source_id=", source_id),
    if (!is.null(chunk_index) && !is.na(chunk_index)) paste0("chunk=", as.integer(chunk_index)),
    if (!is.null(page_number) && !is.na(page_number)) paste0("page=", as.integer(page_number)),
    if (!is.null(page_range) && !is.na(page_range) && nchar(trimws(page_range)) > 0) paste0("page_range=", page_range)
  )

  paste(parts, collapse = "|")
}

#' Decode origin metadata from pipe-delimited format
#'
#' Parses the encoded origin field to extract section hint, DOI, and source type.
#' Gracefully falls back to "general" section on malformed input.
#'
#' @param origin The encoded origin string
#' @return Named list with: base_origin, section_hint, doi, source_type
#' @examples
#' decode_origin_metadata("paper.pdf#page=5|section=conclusion|doi=10.1234/abc|type=pdf")
#' # Returns: list(base_origin="paper.pdf#page=5", section_hint="conclusion",
#' #               doi="10.1234/abc", source_type="pdf")
decode_origin_metadata <- function(origin) {
  # Wrap in tryCatch for graceful fallback
  tryCatch(
    {
      # Split on pipe delimiter
      parts <- strsplit(origin, "\\|", fixed = FALSE)[[1]]

      if (length(parts) == 0) {
        # Empty string
        return(list(
          base_origin = "",
          section_hint = "general",
          doi = NA_character_,
          source_type = NA_character_,
          source_id = NA_character_,
          chunk_index = NA_integer_,
          page_number = NA_integer_,
          page_range = NA_character_
        ))
      }

      # First element is always base_origin
      base_origin <- parts[1]

      # Parse remaining elements as key=value pairs
      metadata <- list(
        section_hint = "general", # Default fallback
        doi = NA_character_,
        source_type = NA_character_,
        source_id = NA_character_,
        chunk_index = NA_integer_,
        page_number = NA_integer_,
        page_range = NA_character_
      )

      if (length(parts) > 1) {
        for (i in 2:length(parts)) {
          kv <- strsplit(parts[i], "=", fixed = TRUE)[[1]]
          if (length(kv) == 2) {
            key <- trimws(kv[1])
            value <- trimws(kv[2])

            if (key == "section") {
              metadata$section_hint <- value
            } else if (key == "doi") {
              metadata$doi <- value
            } else if (key == "type") {
              metadata$source_type <- value
            } else if (key == "source_id") {
              metadata$source_id <- value
            } else if (key == "chunk") {
              metadata$chunk_index <- suppressWarnings(as.integer(value))
            } else if (key == "page") {
              metadata$page_number <- suppressWarnings(as.integer(value))
            } else if (key == "page_range") {
              metadata$page_range <- value
            }
          }
        }
      }

      if (is.na(metadata$source_id) || !nzchar(metadata$source_id)) {
        if (grepl("^abstract:", base_origin)) {
          metadata$source_id <- sub("#.*$", "", sub("^abstract:", "", base_origin))
        } else if (grepl("^document:", base_origin)) {
          metadata$source_id <- sub("#.*$", "", sub("^document:", "", base_origin))
        }
      }

      if (is.na(metadata$page_number)) {
        page_match <- regmatches(base_origin, regexec("#page=(\\d+)", base_origin))[[1]]
        if (length(page_match) >= 2) {
          metadata$page_number <- as.integer(page_match[2])
        }
      }

      if (
        (is.na(metadata$page_range) || !nzchar(metadata$page_range)) &&
          !is.na(metadata$page_number)
      ) {
        metadata$page_range <- as.character(metadata$page_number)
      }

      list(
        base_origin = base_origin,
        section_hint = metadata$section_hint,
        doi = metadata$doi,
        source_type = metadata$source_type,
        source_id = metadata$source_id,
        chunk_index = metadata$chunk_index,
        page_number = metadata$page_number,
        page_range = metadata$page_range
      )
    },
    error = function(e) {
      # Graceful fallback on any parsing error
      list(
        base_origin = origin,
        section_hint = "general",
        doi = NA_character_,
        source_type = NA_character_,
        source_id = NA_character_,
        chunk_index = NA_integer_,
        page_number = NA_integer_,
        page_range = NA_character_
      )
    }
  )
}

# ---- Ragnar Store Management ----

#' Build embed function for the provider layer
#'
#' Creates a self-contained embed function that calls the provider
#' embeddings API. This function is set on ragnar stores at runtime
#' via the S7 @embed property, bypassing ragnar's closure
#' serialization which loses environment references.
#'
#' @param provider provider_config object
#' @param embed_model Embedding model ID
#' @return Function(texts) -> matrix of embeddings
make_embed_function <- function(provider, embed_model, batch_size = 4L) {
  force(provider)
  force(embed_model)
  force(batch_size)
  function(texts) {
    if (length(texts) <= batch_size) {
      result <- tryCatch(
        provider_get_embeddings(provider, embed_model, texts),
        error = function(e) {
          stop("Embedding failed (", provider$name, "): ", e$message)
        }
      )
      return(do.call(rbind, result$embeddings))
    }

    # Batch to avoid exceeding provider limits
    all_embeddings <- list()
    starts <- seq(1, length(texts), by = batch_size)
    for (s in starts) {
      batch <- texts[s:min(s + batch_size - 1L, length(texts))]
      result <- tryCatch(
        provider_get_embeddings(provider, embed_model, batch),
        error = function(e) {
          stop("Embedding failed (", provider$name, "): ", e$message)
        }
      )
      all_embeddings <- c(all_embeddings, result$embeddings)
    }
    do.call(rbind, all_embeddings)
  }
}

#' Get or create RagnarStore for chunk embeddings
#'
#' Uses the provider layer for embeddings. Attaches the embed function
#' at runtime via the S7 @embed property to bypass ragnar's closure
#' serialization bug.
#'
#' @param path Path to the ragnar store database
#' @param provider provider_config object (required for embedding)
#' @param embed_model Embedding model (e.g., "openai/text-embedding-3-small")
#' @return RagnarStore object
get_ragnar_store <- function(
  path = "data/serapeum.ragnar.duckdb",
  provider = NULL,
  embed_model = "openai/text-embedding-3-small"
) {
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)

  # Require provider (needed for embed function; local providers may have NULL api_key)
  if (is.null(provider)) {
    stop("Provider required to create/open ragnar store for embedding")
  }

  embed_fn <- make_embed_function(provider, embed_model)

  if (file.exists(path)) {
    store <- ragnar::ragnar_store_connect(path)
  } else {
    # Store creation eagerly evaluates the embed function to infer
    # embedding_size, so pass the real function here as well.
    store <- ragnar::ragnar_store_create(
      path,
      embed = embed_fn,
      version = 1
    )
  }

  # Attach working embed function at runtime (bypasses serialization)
  store@embed <- embed_fn
  store
}

#' Connect to existing RagnarStore (for retrieval only)
#'
#' Unlike get_ragnar_store(), this only connects to existing stores and
#' does not create new ones. Use this for search/retrieval operations.
#'
#' @param path Path to the ragnar store database
#' @return RagnarStore object or NULL if store doesn't exist
connect_ragnar_store <- function(path = "data/serapeum.ragnar.duckdb") {
  if (!file.exists(path)) {
    return(NULL)
  }

  tryCatch(
    {
      ragnar::ragnar_store_connect(path)
    },
    error = function(e) {
      message("Failed to connect to ragnar store: ", e$message)
      NULL
    }
  )
}

#' Safely disconnect a RagnarStore connection
#'
#' Closes the underlying DuckDB connection if it is still open.
#'
#' @param store RagnarStore object or NULL
#' @return Invisibly NULL
disconnect_ragnar_store <- function(store) {
  if (is.null(store)) {
    return(invisible(NULL))
  }

  tryCatch(DBI::dbDisconnect(store@con, shutdown = TRUE), error = function(e) NULL)
  invisible(NULL)
}

#' Chunk text using ragnar's semantic chunking
#'
#' Wraps ragnar::markdown_chunk() with page number preservation.
#' Processes text page-by-page to maintain citation accuracy.
#'
#' @param pages Character vector of text, one element per page
#' @param origin Document origin identifier (e.g., filename)
#' @param target_size Target chunk size in characters (default: 1600)
#' @param target_overlap Overlap fraction between chunks (default: 0.5)
#' @return Data frame with columns: content, page_number, chunk_index, context, origin
#' Current index schema version
#'
#' Bumped when chunk format changes (e.g., adding contextual headers).
#' Used to detect stale ragnar stores that need re-indexing.
RAGNAR_INDEX_SCHEMA_VERSION <- 3L

#' Prepend a contextual header to chunk content
#'
#' @param content Chunk text content
#' @param paper_title Paper title (or filename fallback)
#' @param section_hint Optional section hint (e.g., "Methods")
#' @return Content with prepended header
prepend_contextual_header <- function(content, paper_title = NULL, section_hint = NULL) {
  # Determine the label
  label <- if (!is.null(paper_title) && !is.na(paper_title) && nchar(trimws(paper_title)) > 0) {
    paper_title
  } else {
    return(content) # No title available, return as-is
  }

  # Add section if available
  if (!is.null(section_hint) && !is.na(section_hint) && nchar(trimws(section_hint)) > 0 && section_hint != "general") {
    header <- sprintf("[%s | Section: %s]\n", label, section_hint)
  } else {
    header <- sprintf("[%s]\n", label)
  }

  paste0(header, content)
}

#' Check if a ragnar store is stale (needs re-indexing)
#'
#' Stale when: schema version is outdated, or the embedding model has changed
#' since the index was built.
#'
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @param current_embed_model Current embedding model ID (optional)
#' @return logical — TRUE if store needs re-indexing
is_ragnar_store_stale <- function(con, notebook_id, current_embed_model = NULL) {
  # Check schema version
  stored_version <- tryCatch(
    {
      key <- paste0("index_schema_version_", notebook_id)
      get_db_setting(con, key)
    },
    error = function(e) NULL
  )

  if (is.null(stored_version)) {
    return(TRUE)
  }
  if (as.integer(stored_version) < RAGNAR_INDEX_SCHEMA_VERSION) {
    return(TRUE)
  }

  # Check embedding model mismatch
  if (!is.null(current_embed_model)) {
    indexed_model <- tryCatch(
      {
        key <- paste0("index_embed_model_", notebook_id)
        get_db_setting(con, key)
      },
      error = function(e) NULL
    )

    if (!is.null(indexed_model) && indexed_model != current_embed_model) {
      return(TRUE)
    }
  }

  FALSE
}

#' Mark a ragnar store's schema version as current
#'
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @param embed_model Optional embedding model ID to record
mark_ragnar_store_current <- function(con, notebook_id, embed_model = NULL) {
  key <- paste0("index_schema_version_", notebook_id)
  save_db_setting(con, key, RAGNAR_INDEX_SCHEMA_VERSION)

  if (!is.null(embed_model)) {
    model_key <- paste0("index_embed_model_", notebook_id)
    save_db_setting(con, model_key, embed_model)
  }
}

format_page_range <- function(first_page, last_page = first_page) {
  if (is.null(first_page) || length(first_page) == 0 || is.na(first_page)) {
    return(NA_character_)
  }
  last_page <- if (is.null(last_page) || length(last_page) == 0 || is.na(last_page)) {
    first_page
  } else {
    last_page
  }
  if (identical(as.integer(first_page), as.integer(last_page))) {
    as.character(as.integer(first_page))
  } else {
    paste0(as.integer(first_page), "-", as.integer(last_page))
  }
}

strip_serapeum_page_markers <- function(text) {
  if (is.null(text) || length(text) == 0 || is.na(text)) {
    return("")
  }
  cleaned <- gsub("\\[\\[SERAPEUM_PAGE_START:[0-9]+\\]\\]", "", text, perl = TRUE)
  cleaned <- gsub("\n{3,}", "\n\n", cleaned)
  trimws(cleaned)
}

build_marked_document <- function(pages) {
  page_count <- length(pages)
  marked_pages <- vapply(
    seq_along(pages),
    function(page_num) {
      page_text <- pages[[page_num]]
      if (is.null(page_text) || is.na(page_text)) {
        page_text <- ""
      }
      sprintf("[[SERAPEUM_PAGE_START:%d]]\n%s", page_num, page_text)
    },
    character(1)
  )

  text <- paste(marked_pages, collapse = "\n\n")
  marker_matches <- gregexpr("\\[\\[SERAPEUM_PAGE_START:([0-9]+)\\]\\]", text, perl = TRUE)[[1]]

  if (identical(marker_matches[1], -1L)) {
    markers <- data.frame(position = integer(), page = integer())
  } else {
    marker_text <- regmatches(text, gregexpr("\\[\\[SERAPEUM_PAGE_START:([0-9]+)\\]\\]", text, perl = TRUE))[[1]]
    markers <- data.frame(
      position = as.integer(marker_matches),
      page = as.integer(sub(".*:([0-9]+)\\]\\]", "\\1", marker_text)),
      stringsAsFactors = FALSE
    )
  }

  list(text = text, markers = markers, page_count = page_count)
}

page_span_for_offsets <- function(markers, start_offset, end_offset, fallback_page = 1L) {
  if (!is.data.frame(markers) || nrow(markers) == 0) {
    return(list(first = as.integer(fallback_page), last = as.integer(fallback_page)))
  }

  start_candidates <- markers$page[markers$position <= start_offset]
  end_candidates <- markers$page[markers$position <= end_offset]

  first_page <- if (length(start_candidates) > 0) tail(start_candidates, 1) else markers$page[1]
  last_page <- if (length(end_candidates) > 0) tail(end_candidates, 1) else first_page

  list(first = as.integer(first_page), last = as.integer(max(first_page, last_page)))
}

page_span_for_chunk <- function(raw_chunk, marked_doc, markers, search_start = 1L, fallback_page = 1L) {
  if (!is.null(raw_chunk) && length(raw_chunk) > 0 && !is.na(raw_chunk) && nzchar(raw_chunk)) {
    search_region <- substring(marked_doc, search_start)
    loc <- regexpr(raw_chunk, search_region, fixed = TRUE)[[1]]
    if (!identical(loc, -1L)) {
      start_offset <- as.integer(search_start + loc - 1L)
      end_offset <- as.integer(start_offset + nchar(raw_chunk) - 1L)
      span <- page_span_for_offsets(markers, start_offset, end_offset, fallback_page)
      span$next_start <- end_offset + 1L
      return(span)
    }
  }

  marker_text <- regmatches(
    raw_chunk,
    gregexpr("\\[\\[SERAPEUM_PAGE_START:([0-9]+)\\]\\]", raw_chunk, perl = TRUE)
  )[[1]]
  if (length(marker_text) > 0 && !identical(marker_text[1], -1L)) {
    marker_pages <- as.integer(sub(".*:([0-9]+)\\]\\]", "\\1", marker_text))
    leading <- sub("\\[\\[SERAPEUM_PAGE_START:[0-9]+\\]\\].*$", "", raw_chunk, perl = TRUE)
    first_page <- min(marker_pages)
    if (nzchar(trimws(strip_serapeum_page_markers(leading)))) {
      first_page <- max(1L, first_page - 1L)
    }
    return(list(first = first_page, last = max(marker_pages), next_start = search_start))
  }

  list(first = as.integer(fallback_page), last = as.integer(fallback_page), next_start = search_start)
}

chunk_with_ragnar <- function(pages, origin, target_size = 1600, target_overlap = 0.5, paper_title = NULL) {
  all_chunks <- data.frame(
    content = character(),
    page_number = integer(),
    page_range = character(),
    chunk_index = integer(),
    context = character(),
    origin = character(),
    section_hint = character(),
    stringsAsFactors = FALSE
  )

  if (length(pages) == 0) {
    return(all_chunks)
  }

  marked <- build_marked_document(pages)
  if (!nzchar(trimws(strip_serapeum_page_markers(marked$text)))) {
    return(all_chunks)
  }

  md_doc <- ragnar::MarkdownDocument(marked$text, origin = origin)

  doc_chunks <- tryCatch(
    {
      ragnar::markdown_chunk(
        md_doc,
        target_size = target_size,
        target_overlap = target_overlap,
        context = TRUE
      )
    },
    error = function(e) {
      data.frame(
        text = marked$text,
        context = "",
        stringsAsFactors = FALSE
      )
    }
  )

  if (nrow(doc_chunks) == 0) {
    return(all_chunks)
  }

  search_start <- 1L
  fallback_page <- 1L

  for (i in seq_len(nrow(doc_chunks))) {
    raw_text <- if ("text" %in% names(doc_chunks)) doc_chunks$text[i] else marked$text
    raw_context <- if ("context" %in% names(doc_chunks)) doc_chunks$context[i] else ""

    if (is.null(raw_text) || length(raw_text) == 0 || is.na(raw_text) || nchar(trimws(raw_text)) == 0) {
      next
    }

    span <- page_span_for_chunk(
      raw_text,
      marked$text,
      marked$markers,
      search_start = search_start,
      fallback_page = fallback_page
    )
    search_start <- if (is.null(span$next_start)) search_start else span$next_start
    fallback_page <- span$last

    chunk_text <- strip_serapeum_page_markers(raw_text)
    chunk_context <- strip_serapeum_page_markers(if (is.null(raw_context)) "" else raw_context)
    if (nchar(trimws(chunk_text)) == 0) {
      next
    }

    section_hint <- "general"
    if (exists("detect_section_hint", mode = "function")) {
      section_hint <- tryCatch(
        detect_section_hint(chunk_text, span$first, marked$page_count),
        error = function(e) "general"
      )
    }

    if (!is.null(paper_title)) {
      chunk_text <- prepend_contextual_header(chunk_text, paper_title, section_hint)
    }

    page_range <- format_page_range(span$first, span$last)
    page_origin <- sprintf("%s#page=%d", origin, span$first)

    all_chunks <- rbind(
      all_chunks,
      data.frame(
        content = chunk_text,
        page_number = span$first,
        page_range = page_range,
        chunk_index = nrow(all_chunks),
        context = chunk_context,
        origin = page_origin,
        section_hint = section_hint,
        stringsAsFactors = FALSE
      )
    )
  }

  all_chunks
}

# ---- Store Lifecycle ----

#' Ensure ragnar store exists for a notebook (lazy creation)
#'
#' Gets the path for a notebook's ragnar store and either connects to it
#' (if it exists) or creates it (if it doesn't). Creation is lazy — only
#' happens when first needed for embedding operations.
#'
#' Per user decision: shows brief notification during creation, blocks
#' embedding action on creation failure.
#'
#' @param notebook_id Notebook ID (UUID)
#' @param session Shiny session for notifications (optional)
#' @param provider provider_config object (required for store creation)
#' @param embed_model Embedding model ID
#' @return RagnarStore connection or NULL on error
#' @examples
#' store <- ensure_ragnar_store("notebook-id", session, provider, "openai/text-embedding-3-small")
ensure_ragnar_store <- function(
  notebook_id,
  session = NULL,
  provider = NULL,
  embed_model = "openai/text-embedding-3-small"
) {
  store_path <- get_notebook_ragnar_path(notebook_id)

  # If store exists, connect and attach embed function
  if (file.exists(store_path)) {
    store <- ragnar::ragnar_store_connect(store_path)
    # Attach working embed function (bypasses broken serialized closure)
    if (!is.null(provider) && !is.null(provider$api_key) && nchar(provider$api_key) > 0) {
      store@embed <- make_embed_function(provider, embed_model)
    }
    return(store)
  }

  # Store doesn't exist - create it with brief notification
  if (!is.null(session)) {
    shiny::showNotification(
      "Setting up search index...",
      type = "message",
      duration = 3
    )
  }

  # Attempt creation with error handling
  store <- tryCatch(
    {
      get_ragnar_store(
        path = store_path,
        provider = provider,
        embed_model = embed_model
      )
    },
    error = function(e) {
      # Creation failed - show persistent error notification
      error_msg <- paste("Failed to create search index:", e$message)
      message("[store_lifecycle] ", error_msg)

      if (!is.null(session)) {
        shiny::showNotification(
          error_msg,
          type = "error",
          duration = NULL
        )
      }

      NULL
    }
  )

  store
}

#' Check integrity of a ragnar store file
#'
#' Pure function that verifies a store file exists and can be opened.
#' Returns structured result for programmatic decision-making.
#'
#' @param store_path Path to ragnar store database file
#' @return List with ok (logical), missing (logical if store not found), error (character if failed)
#' @examples
#' result <- check_store_integrity("data/ragnar/notebook-id.duckdb")
#' if (!result$ok) { rebuild_store() }
check_store_integrity <- function(store_path) {
  # Check if file exists
  if (!file.exists(store_path)) {
    return(list(
      ok = FALSE,
      missing = TRUE,
      error = "Store file not found"
    ))
  }

  # Try to connect and, when populated, verify BM25 retrieval works.
  tryCatch(
    {
      store <- ragnar::ragnar_store_connect(store_path)
      on.exit(disconnect_ragnar_store(store), add = TRUE)

      chunk_count <- DBI::dbGetQuery(store@con, "SELECT COUNT(*) as n FROM chunks")$n[1]
      if (!is.na(chunk_count) && chunk_count > 0) {
        ragnar::ragnar_retrieve_bm25(store, "__integrity_probe__", top_k = 1L)
      }

      list(ok = TRUE)
    },
    error = function(e) {
      list(
        ok = FALSE,
        missing = FALSE,
        error = e$message
      )
    }
  )
}

#' Convert a low-level store integrity error into user-facing copy
#'
#' @param error_message Technical error string
#' @return Short user-facing summary
summarize_store_integrity_error <- function(error_message) {
  if (is.null(error_message) || nchar(trimws(error_message)) == 0) {
    return("The search index could not be validated.")
  }

  if (grepl("match_bm25", error_message, fixed = TRUE)) {
    return("The full-text portion of the search index is missing or damaged.")
  }

  if (grepl("Store file not found", error_message, fixed = TRUE)) {
    return("The search index files are missing.")
  }

  "The search index could not be opened correctly."
}

#' Clear ragnar sentinel markers in the main chunks table
#'
#' Removes the lightweight `ragnar_indexed` status marker for source rows that
#' are no longer present in the per-notebook store.
#'
#' @param con DuckDB connection (main app database)
#' @param source_ids Character vector of source IDs to clear
#' @param source_type Source type ("abstract" or "document")
#' @return Invisibly NULL
clear_ragnar_indexed_marks <- function(con, source_ids, source_type = "document") {
  if (length(source_ids) == 0) {
    return(invisible(NULL))
  }

  tryCatch(
    {
      placeholders <- paste(rep("?", length(source_ids)), collapse = ", ")
      DBI::dbExecute(
        con,
        sprintf(
          "UPDATE chunks SET embedding = NULL WHERE source_id IN (%s) AND source_type = ? AND embedding = 'ragnar_indexed'",
          placeholders
        ),
        c(as.list(source_ids), source_type)
      )
      invisible(NULL)
    },
    error = function(e) {
      message("[ragnar] clear_ragnar_indexed_marks failed: ", e$message)
      invisible(NULL)
    }
  )
}

#' Reconcile document embedding status markers with the notebook ragnar store
#'
#' Compares document filenames in the main DB against chunk origins in the
#' per-notebook ragnar store and updates `chunks.embedding` sentinel markers to
#' match what is actually present in the store.
#'
#' @param con DuckDB connection (main app database)
#' @param notebook_id Notebook ID (UUID)
#' @return List with counts and store presence metadata
sync_document_ragnar_statuses <- function(con, notebook_id) {
  docs <- list_documents(con, notebook_id)
  if (nrow(docs) == 0) {
    return(list(
      documents = 0L,
      present = 0L,
      marked = 0L,
      cleared = 0L,
      store_exists = FALSE
    ))
  }

  current_marked <- DBI::dbGetQuery(
    con,
    "
    SELECT DISTINCT c.source_id
    FROM chunks c
    WHERE c.source_type = 'document'
      AND c.embedding IS NOT NULL
      AND c.source_id IN (SELECT id FROM documents WHERE notebook_id = ?)
  ",
    list(notebook_id)
  )$source_id

  store_path <- get_notebook_ragnar_path(notebook_id)
  if (!file.exists(store_path)) {
    clear_ragnar_indexed_marks(con, current_marked, source_type = "document")
    return(list(
      documents = nrow(docs),
      present = 0L,
      marked = 0L,
      cleared = length(current_marked),
      store_exists = FALSE
    ))
  }

  store_con <- DBI::dbConnect(duckdb::duckdb(), dbdir = store_path, read_only = TRUE)
  on.exit(DBI::dbDisconnect(store_con, shutdown = TRUE), add = TRUE)

  origins <- DBI::dbGetQuery(store_con, "SELECT DISTINCT origin FROM chunks")$origin
  decoded <- lapply(origins, decode_origin_metadata)
  origin_source_ids <- vapply(
    decoded,
    function(d) {
      if (!is.na(d$source_id) && nzchar(d$source_id)) d$source_id else NA_character_
    },
    character(1)
  )
  origin_bases <- vapply(decoded, function(d) d$base_origin, character(1))
  present_mask <- vapply(
    seq_len(nrow(docs)),
    function(i) {
      doc_id <- docs$id[i]
      filename <- docs$filename[i]
      doc_id %in% origin_source_ids || any(startsWith(origin_bases, paste0(filename, "#")))
    },
    logical(1)
  )

  present_ids <- docs$id[present_mask]
  missing_ids <- docs$id[!present_mask]
  cleared_ids <- intersect(current_marked, missing_ids)

  mark_as_ragnar_indexed(con, present_ids, source_type = "document")
  clear_ragnar_indexed_marks(con, cleared_ids, source_type = "document")

  list(
    documents = nrow(docs),
    present = length(present_ids),
    marked = length(present_ids),
    cleared = length(cleared_ids),
    store_exists = TRUE
  )
}

#' Delete a notebook's ragnar store file
#'
#' Removes the ragnar store file and associated DuckDB temp files from disk.
#' Per user decision: logs warnings but doesn't fail if deletion errors occur.
#'
#' @param notebook_id Notebook ID (UUID)
#' @return TRUE if file was removed or didn't exist, FALSE if removal failed
#' @examples
#' deleted <- delete_notebook_store("notebook-id")
delete_notebook_store <- function(notebook_id) {
  store_path <- get_notebook_ragnar_path(notebook_id)
  sidecar_paths <- c(store_path, paste0(store_path, ".wal"), paste0(store_path, ".tmp"))

  # If file doesn't exist, consider it already deleted
  if (!file.exists(store_path)) {
    suppressWarnings(file.remove(sidecar_paths[sidecar_paths != store_path]))
    return(TRUE)
  }

  # DuckDB can hold Windows file handles briefly after disconnect.
  # Retry a few times before declaring failure.
  for (attempt in seq_len(5)) {
    result <- tryCatch(file.remove(store_path), error = function(e) FALSE)

    if (!result) {
      message("[store_lifecycle] file.remove returned FALSE for: ", store_path, " (attempt ", attempt, "/5)")
    } else {
      suppressWarnings(tryCatch(file.remove(sidecar_paths[-1]), error = function(e) {}))
    }

    if (!file.exists(store_path)) {
      suppressWarnings(tryCatch(file.remove(sidecar_paths[-1]), error = function(e) {}))
      return(TRUE)
    }

    Sys.sleep(0.2)
  }

  FALSE
}

#' Find orphaned store files with no matching notebook
#'
#' Scans the ragnar directory for store files that don't have a corresponding
#' notebook in the database. Used for manual cleanup via app settings.
#'
#' @param con DuckDB connection (to check valid notebook IDs)
#' @return Character vector of orphaned store file paths
#' @examples
#' orphans <- find_orphaned_stores(con)
#' if (length(orphans) > 0) { lapply(orphans, file.remove) }
find_orphaned_stores <- function(con) {
  # Get valid notebook IDs from database
  valid_ids <- DBI::dbGetQuery(con, "SELECT id FROM notebooks")$id

  # Check if ragnar directory exists
  ragnar_dir <- file.path("data", "ragnar")
  if (!dir.exists(ragnar_dir)) {
    return(character(0))
  }

  # List all .duckdb files in ragnar directory
  store_files <- list.files(
    ragnar_dir,
    pattern = "\\.duckdb$",
    full.names = TRUE
  )

  # Filter to orphans (files whose basename ID is not in valid_ids)
  orphans <- Filter(
    function(file_path) {
      # Extract notebook_id from filename (remove .duckdb extension)
      basename_file <- basename(file_path)
      notebook_id <- sub("\\.duckdb$", "", basename_file)

      # Exclude .wal and .tmp files
      if (grepl("\\.(wal|tmp)$", basename_file)) {
        return(FALSE)
      }

      # Is this ID missing from valid notebooks?
      !(notebook_id %in% valid_ids)
    },
    store_files
  )

  orphans
}

#' Write reindex progress to file
#'
#' Writes progress information in pipe-delimited format for cross-process polling.
#' Format: "count|total|pct|message"
#'
#' @param progress_file Path to progress file
#' @param count Current item number
#' @param total Total items
#' @param name Human-readable item name (will be truncated to 60 chars)
#' @return Invisibly NULL
write_reindex_progress <- function(progress_file, count, total, name) {
  if (is.null(progress_file)) {
    return(invisible(NULL))
  }
  pct <- round(count / max(total, 1) * 100)
  msg <- paste0("Embedding ", count, " of ", total, ": ", name)
  tryCatch(
    writeLines(paste(count, total, pct, msg, sep = "|"), progress_file),
    error = function(e) NULL
  )
  if (exists("async_task_emit_progress", mode = "function")) {
    async_task_emit_progress(
      "reindex",
      msg,
      metadata = list(count = count, total = total, pct = pct)
    )
  }
  invisible(NULL)
}

#' Invoke a reindex progress callback with backward-compatible arity
#'
#' Older callers accept `(count, total)` while newer ones accept
#' `(count, total, item_name)`. Support both.
#'
#' @param progress_callback Callback function or NULL
#' @param count Current item number
#' @param total Total items
#' @param item_name Human-readable item name
#' @return Invisibly NULL
invoke_reindex_progress_callback <- function(progress_callback, count, total, item_name) {
  if (is.null(progress_callback)) {
    return(invisible(NULL))
  }

  callback_formals <- tryCatch(names(formals(progress_callback)), error = function(e) NULL)
  supports_item_name <- !is.null(callback_formals) &&
    ("..." %in% callback_formals || length(callback_formals) >= 3)

  if (supports_item_name) {
    progress_callback(count, total, item_name)
  } else {
    progress_callback(count, total)
  }

  invisible(NULL)
}

#' Read reindex progress from file
#'
#' Reads progress information written by write_reindex_progress() for cross-process
#' progress polling. Returns initializing state if file doesn't exist.
#'
#' @param progress_file Path to progress file
#' @return List with count, total, pct, message
read_reindex_progress <- function(progress_file) {
  if (is.null(progress_file) || !file.exists(progress_file)) {
    return(list(count = 0, total = 0, pct = 0, message = "Initializing..."))
  }
  line <- tryCatch(readLines(progress_file, n = 1, warn = FALSE), error = function(e) "0|0|0|Initializing...")
  parts <- strsplit(line, "\\|", fixed = FALSE)[[1]]
  if (length(parts) < 4) {
    return(list(count = 0, total = 0, pct = 0, message = "Initializing..."))
  }
  list(
    count = as.integer(parts[1]),
    total = as.integer(parts[2]),
    pct = as.integer(parts[3]),
    message = paste(parts[4:length(parts)], collapse = "|")
  )
}

#' Rebuild a notebook's ragnar store from scratch
#'
#' Deletes the existing store, re-chunks all documents, re-embeds all abstracts,
#' and rebuilds the search index. Used for corruption recovery and async re-indexing.
#'
#' Per user decision: shows progress via callback, doesn't block other notebook
#' operations (search/RAG disabled during rebuild).
#'
#' Supports async use via mirai workers: pass db_path so the worker can open its own
#' DBI connection (mirai workers cannot receive serialized connections). Use interrupt_flag
#' and progress_file for cross-process cancellation and progress polling.
#'
#' @param notebook_id Notebook ID (UUID)
#' @param con DuckDB connection (to get documents and abstracts); ignored if db_path provided
#' @param provider provider_config object (for embedding)
#' @param embed_model Embedding model ID (OpenRouter format)
#' @param progress_callback Optional function(count, total, name) called after each item
#' @param interrupt_flag Path to interrupt flag file (for cross-process cancellation via mirai)
#' @param progress_file Path to progress file (for cross-process progress reporting)
#' @param db_path When provided, open own DBI connection (mirai workers cannot receive serialized con)
#' @return List with success (logical), count (integer), partial (logical), error (character if failed)
#' @examples
#' result <- rebuild_notebook_store(notebook_id, con, provider, "openai/text-embedding-3-small")
rebuild_notebook_store <- function(
  notebook_id,
  con = NULL,
  provider,
  embed_model,
  progress_callback = NULL,
  interrupt_flag = NULL,
  progress_file = NULL,
  db_path = NULL,
  documents = NULL,
  abstracts = NULL
) {
  # If pre-fetched data not provided, read from DB
  if (is.null(documents) || is.null(abstracts)) {
    # If db_path provided, open own connection (for mirai workers)
    own_con <- FALSE
    if (!is.null(db_path) && is.null(con)) {
      con <- DBI::dbConnect(duckdb::duckdb(), dbdir = db_path)
      own_con <- TRUE
      on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)
    }
  }

  tryCatch(
    {
      store_path <- get_notebook_ragnar_path(notebook_id)

      # Delete existing store file and all DuckDB sidecar files
      deleted <- delete_notebook_store(notebook_id)
      if (!deleted || file.exists(store_path)) {
        for (suffix in c("", ".wal", ".tmp")) {
          suppressWarnings(file.remove(paste0(store_path, suffix)))
        }
        if (file.exists(store_path)) {
          stop("Could not delete existing store file: ", store_path)
        }
      }

      # Get documents and abstracts (use pre-fetched data if available)
      if (is.null(documents)) {
        documents <- list_documents(con, notebook_id)
      }
      if (is.null(abstracts)) {
        abstracts <- list_abstracts(con, notebook_id)
      }

      total_items <- nrow(documents) + nrow(abstracts)
      count <- 0

      # If no content, nothing to rebuild
      if (total_items == 0) {
        return(list(success = TRUE, count = 0, partial = FALSE, error = NULL))
      }

      # Create new store
      store <- get_ragnar_store(
        path = store_path,
        provider = provider,
        embed_model = embed_model
      )

      # Re-chunk and embed all documents
      if (nrow(documents) > 0) {
        for (i in seq_len(nrow(documents))) {
          # Check for cancellation before each item
          if (!is.null(interrupt_flag) && check_interrupt(interrupt_flag)) {
            message("[ragnar] Rebuild interrupted after ", count, " of ", total_items, " items")
            DBI::dbDisconnect(store@con, shutdown = TRUE)
            return(list(success = FALSE, count = count, partial = TRUE, error = "Cancelled by user"))
          }

          doc <- documents[i, ]
          item_name <- substr(doc$filename, 1, 60)

          # Chunk the document (with contextual header using filename as title)
          full_text <- if (!is.null(doc$full_text) && !is.na(doc$full_text)) doc$full_text else ""
          pages <- strsplit(full_text, "\f", fixed = TRUE)[[1]]
          doc_title <- sub("\\.[^.]+$", "", doc$filename) # Strip file extension for cleaner header
          chunks <- chunk_with_ragnar(pages, doc$filename, paper_title = doc_title)

          if (!is.null(con)) {
            DBI::dbExecute(
              con,
              "DELETE FROM chunks WHERE source_id = ? AND source_type = 'document'",
              list(doc$id)
            )
            if (nrow(chunks) > 0) {
              for (chunk_i in seq_len(nrow(chunks))) {
                chunk <- chunks[chunk_i, ]
                create_chunk(
                  con,
                  doc$id,
                  "document",
                  chunk$chunk_index,
                  chunk$content,
                  page_number = chunk$page_number,
                  section_hint = if ("section_hint" %in% names(chunk)) chunk$section_hint else "general",
                  page_range = if ("page_range" %in% names(chunk)) chunk$page_range else NULL
                )
              }
            }
          }

          # Insert chunks to store
          insert_chunks_to_ragnar(store, chunks, doc$id, "document")

          count <- count + 1

          if (!is.null(progress_file)) {
            write_reindex_progress(progress_file, count, total_items, item_name)
          }
          invoke_reindex_progress_callback(progress_callback, count, total_items, item_name)
        }
      }

      # Re-embed all abstracts (skip those with NA/empty abstract text)
      if (nrow(abstracts) > 0) {
        for (i in seq_len(nrow(abstracts))) {
          # Check for cancellation before each item
          if (!is.null(interrupt_flag) && check_interrupt(interrupt_flag)) {
            message("[ragnar] Rebuild interrupted after ", count, " of ", total_items, " items")
            DBI::dbDisconnect(store@con, shutdown = TRUE)
            return(list(success = FALSE, count = count, partial = TRUE, error = "Cancelled by user"))
          }

          abstract <- abstracts[i, ]

          # Skip abstracts without text (e.g., BibTeX imports without abstracts)
          if (is.na(abstract$abstract) || nchar(trimws(abstract$abstract)) == 0) {
            count <- count + 1
            next
          }

          # Derive human-readable item name for progress display
          item_name <- if (!is.null(abstract$title) && !is.na(abstract$title) && nchar(abstract$title) > 0) {
            substr(abstract$title, 1, 60)
          } else if (!is.null(abstract$first_author) && !is.na(abstract$first_author)) {
            substr(paste0(abstract$first_author, " et al."), 1, 60)
          } else {
            substr(paste0("abstract:", abstract$id), 1, 60)
          }

          # Create single-chunk data frame for abstract
          origin <- encode_origin_metadata(
            paste0("abstract:", abstract$id),
            section_hint = "general",
            doi = if (!is.na(abstract$doi)) abstract$doi else NULL,
            source_type = "abstract"
          )

          # Prepend contextual header with paper title (fixes #159 for abstracts)
          abstract_content <- abstract$abstract
          abstract_label <- if (!is.null(abstract$title) && !is.na(abstract$title) && nchar(abstract$title) > 0) {
            abstract$title
          } else if (!is.null(abstract$doi) && !is.na(abstract$doi) && nchar(abstract$doi) > 0) {
            abstract$doi
          } else {
            "Untitled"
          }
          abstract_content <- prepend_contextual_header(abstract_content, abstract_label)

          abstract_chunks <- data.frame(
            content = abstract_content,
            page_number = NA_integer_,
            chunk_index = 0,
            context = "",
            origin = origin,
            stringsAsFactors = FALSE
          )

          insert_chunks_to_ragnar(store, abstract_chunks, abstract$id, "abstract")

          count <- count + 1

          if (!is.null(progress_file)) {
            write_reindex_progress(progress_file, count, total_items, item_name)
          }
          invoke_reindex_progress_callback(progress_callback, count, total_items, item_name)
        }
      }

      # Build the index
      build_ragnar_index(store)

      # Mark store schema as current
      if (!is.null(con)) {
        mark_ragnar_store_current(con, notebook_id, embed_model)
      }

      # Disconnect store
      DBI::dbDisconnect(store@con, shutdown = TRUE)

      list(success = TRUE, count = total_items, partial = FALSE, error = NULL)
    },
    error = function(e) {
      list(
        success = FALSE,
        error = e$message,
        count = if (exists("count")) count else 0,
        partial = FALSE
      )
    }
  )
}

#' Delete document chunks from ragnar store
#'
#' Removes all chunks for a specific document from the notebook's ragnar store.
#' Matches by filename prefix in the origin field (format: filename#page=N|...).
#'
#' @param notebook_id Notebook ID (UUID)
#' @param filename Legacy document filename whose chunks should be deleted
#' @param document_id Stable document ID whose chunks should be deleted
#' @return Invisibly NULL
delete_document_chunks_from_ragnar <- function(notebook_id, filename = NULL, document_id = NULL) {
  tryCatch(
    {
      store_path <- get_notebook_ragnar_path(notebook_id)

      if (!file.exists(store_path)) {
        return(invisible(NULL))
      }

      con <- DBI::dbConnect(duckdb::duckdb(), dbdir = store_path)
      on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)

      deleted <- 0L
      if (!is.null(document_id) && !is.na(document_id) && nzchar(document_id)) {
        deleted <- deleted +
          DBI::dbExecute(
            con,
            "DELETE FROM chunks WHERE origin LIKE ? OR origin LIKE ?",
            list(paste0("document:", document_id, "%"), paste0("%source_id=", document_id, "%"))
          )
      }

      if (!is.null(filename) && !is.na(filename) && nzchar(filename)) {
        deleted <- deleted +
          DBI::dbExecute(
            con,
            "DELETE FROM chunks WHERE origin LIKE ?",
            list(paste0(filename, "#%"))
          )
      }

      label <- if (!is.null(document_id) && !is.na(document_id) && nzchar(document_id)) {
        document_id
      } else if (!is.null(filename) && !is.na(filename) && nzchar(filename)) {
        filename
      } else {
        "<unknown>"
      }
      message("[ragnar] Deleted ", deleted, " chunks for document: ", label)
      invisible(NULL)
    },
    error = function(e) {
      label <- if (!is.null(document_id) && !is.na(document_id) && nzchar(document_id)) {
        document_id
      } else if (!is.null(filename) && !is.na(filename) && nzchar(filename)) {
        filename
      } else {
        "<unknown>"
      }
      message("[ragnar] Document chunk deletion failed for ", label, ": ", e$message)
      invisible(NULL)
    }
  )
}

#' Delete abstract chunks from ragnar store
#'
#' Removes all chunks for a specific abstract from the notebook's ragnar store.
#' Used when an abstract is removed from a notebook to keep the store consistent.
#'
#' @param notebook_id Notebook ID (UUID)
#' @param abstract_id Abstract ID whose chunks should be deleted
#' @return Invisibly NULL
#' @examples
#' delete_abstract_chunks_from_ragnar("notebook-id", "abstract-id")
delete_abstract_chunks_from_ragnar <- function(notebook_id, abstract_id) {
  tryCatch(
    {
      store_path <- get_notebook_ragnar_path(notebook_id)

      # If store doesn't exist, nothing to delete
      if (!file.exists(store_path)) {
        return(invisible(NULL))
      }

      con <- DBI::dbConnect(duckdb::duckdb(), dbdir = store_path)
      on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)

      origin_prefix <- paste0("abstract:", abstract_id)
      DBI::dbExecute(con, "DELETE FROM chunks WHERE origin LIKE ?", list(paste0(origin_prefix, "%")))

      message("[ragnar] Deleted chunks for abstract: ", abstract_id)
      invisible(NULL)
    },
    error = function(e) {
      message("[ragnar] Chunk deletion failed for ", abstract_id, ": ", e$message)
      invisible(NULL)
    }
  )
}

#' Mark chunks as indexed in ragnar store
#'
#' Updates the embedding sentinel value in the chunks table to indicate that
#' specified source items have been embedded into ragnar. Used to track which
#' abstracts/documents have been indexed without querying the ragnar store directly.
#'
#' @param con DuckDB connection (main app database)
#' @param source_ids Character vector of source IDs to mark as indexed
#' @param source_type Source type ("abstract" or "document")
#' @return Invisibly NULL
#' @examples
#' mark_as_ragnar_indexed(con, c("id1", "id2"), "abstract")
mark_as_ragnar_indexed <- function(con, source_ids, source_type = "abstract") {
  if (length(source_ids) == 0) {
    return(invisible(NULL))
  }

  tryCatch(
    {
      placeholders <- paste(rep("?", length(source_ids)), collapse = ", ")
      DBI::dbExecute(
        con,
        sprintf(
          "UPDATE chunks SET embedding = 'ragnar_indexed' WHERE source_id IN (%s) AND source_type = ?",
          placeholders
        ),
        c(as.list(source_ids), source_type)
      )
      invisible(NULL)
    },
    error = function(e) {
      message("[ragnar] mark_as_ragnar_indexed failed: ", e$message)
      invisible(NULL)
    }
  )
}

#' Insert chunks into ragnar store with metadata
#'
#' Converts our chunk format to ragnar's expected format and inserts.
#'
#' @param store RagnarStore object
#' @param chunks Data frame from chunk_with_ragnar()
#' @param source_id Our internal document/abstract ID
#' @param source_type "document" or "abstract"
#' @return Invisibly returns the store
insert_chunks_to_ragnar <- function(store, chunks, source_id, source_type) {
  if (nrow(chunks) == 0) {
    return(invisible(store))
  }

  chunks$origin <- vapply(
    seq_len(nrow(chunks)),
    function(i) {
      page_number <- if ("page_number" %in% names(chunks)) chunks$page_number[i] else NA_integer_
      page_range <- if ("page_range" %in% names(chunks)) chunks$page_range[i] else NA_character_
      chunk_index <- if ("chunk_index" %in% names(chunks)) chunks$chunk_index[i] else i - 1L
      existing <- if ("origin" %in% names(chunks)) decode_origin_metadata(chunks$origin[i]) else NULL
      section_hint <- if ("section_hint" %in% names(chunks)) {
        chunks$section_hint[i]
      } else if (!is.null(existing) && !is.na(existing$section_hint) && nzchar(existing$section_hint)) {
        existing$section_hint
      } else {
        "general"
      }
      if (is.na(section_hint) || !nzchar(section_hint)) {
        section_hint <- "general"
      }
      row_source_id <- if (
        !is.null(existing) &&
          !is.na(existing$source_id) &&
          nzchar(existing$source_id)
      ) {
        existing$source_id
      } else {
        source_id
      }

      base_origin <- if (identical(source_type, "abstract")) {
        paste0("abstract:", row_source_id)
      } else {
        if (is.na(page_number)) {
          paste0("document:", row_source_id)
        } else {
          paste0("document:", row_source_id, "#page=", as.integer(page_number))
        }
      }

      encode_origin_metadata(
        base_origin,
        section_hint = section_hint,
        doi = NULL,
        source_type = source_type,
        source_id = row_source_id,
        chunk_index = chunk_index,
        page_number = page_number,
        page_range = page_range
      )
    },
    character(1)
  )

  # Prepare chunks for ragnar (version 1 format: origin, hash, text)
  ragnar_chunks <- data.frame(
    origin = chunks$origin,
    hash = vapply(
      seq_len(nrow(chunks)),
      function(i) {
        page_number <- if ("page_number" %in% names(chunks)) chunks$page_number[i] else NA_integer_
        page_range <- if ("page_range" %in% names(chunks)) chunks$page_range[i] else NA_character_
        chunk_index <- if ("chunk_index" %in% names(chunks)) chunks$chunk_index[i] else i - 1L
        rlang::hash(paste(chunks$content[i], page_number, page_range, chunk_index, sep = "|"))
      },
      character(1)
    ),
    text = chunks$content,
    stringsAsFactors = FALSE
  )

  # Store additional metadata in a separate lookup
  # (ragnar doesn't natively support custom metadata, so we track separately)
  attr(ragnar_chunks, "serapeum_metadata") <- list(
    source_id = source_id,
    source_type = source_type,
    page_numbers = if ("page_number" %in% names(chunks)) chunks$page_number else rep(NA_integer_, nrow(chunks)),
    page_ranges = if ("page_range" %in% names(chunks)) chunks$page_range else rep(NA_character_, nrow(chunks)),
    section_hints = if ("section_hint" %in% names(chunks)) chunks$section_hint else rep("general", nrow(chunks)),
    contexts = if ("context" %in% names(chunks)) chunks$context else rep("", nrow(chunks))
  )

  ragnar::ragnar_store_insert(store, ragnar_chunks)
  invisible(store)
}

#' Enrich retrieval results with parsed metadata from origin field
#'
#' Shared metadata parser used by both retrieve_with_ragnar and
#' retrieve_split_rrf. Also resolves abstract titles from the DB
#' when a connection is provided (fixes #159).
#'
#' @param results Data frame from ragnar retrieval
#' @param con Optional DuckDB connection for abstract title lookup
#' @return Data frame with added source_type, page_number, doc_name, abstract_title columns
enrich_retrieval_results <- function(results, con = NULL) {
  if (nrow(results) == 0 || !"origin" %in% names(results)) {
    return(results)
  }

  results$source_type <- vapply(
    results$origin,
    function(o) {
      if (grepl("^abstract:", o)) "abstract" else "document"
    },
    character(1)
  )

  results$page_number <- vapply(
    results$origin,
    function(o) {
      match <- regmatches(o, regexec("#page=(\\d+)", o))[[1]]
      if (length(match) >= 2) as.integer(match[2]) else NA_integer_
    },
    integer(1)
  )

  results$doc_name <- vapply(
    results$origin,
    function(o) {
      if (grepl("^abstract:", o)) {
        NA_character_
      } else {
        sub("#page=\\d+.*$", "", o)
      }
    },
    character(1)
  )

  # Resolve abstract metadata from DB (#159)
  # Initialize all metadata columns
  results$abstract_title <- NA_character_
  results$abstract_authors <- NA_character_
  results$abstract_year <- NA_integer_
  results$doc_authors <- NA_character_
  results$doc_year <- NA_integer_

  if (!is.null(con)) {
    for (i in seq_len(nrow(results))) {
      o <- results$origin[i]

      if (grepl("^abstract:", o)) {
        # Extract abstract ID (strip prefix and any pipe-delimited metadata)
        abstract_id <- sub("\\|.*$", "", sub("^abstract:", "", o))

        tryCatch(
          {
            row <- DBI::dbGetQuery(
              con,
              "SELECT title, authors, year FROM abstracts WHERE id = ? LIMIT 1",
              list(abstract_id)
            )
            if (nrow(row) > 0) {
              results$abstract_title[i] <- if (!is.na(row$title[1]) && nchar(row$title[1]) > 0) {
                row$title[1]
              } else {
                "[Abstract]"
              }
              results$abstract_authors[i] <- if (!is.na(row$authors[1])) row$authors[1] else NA_character_
              results$abstract_year[i] <- if (!is.na(row$year[1])) as.integer(row$year[1]) else NA_integer_
            } else {
              results$abstract_title[i] <- "[Abstract]"
            }
          },
          error = function(e) {
            results$abstract_title[i] <<- "[Abstract]"
          }
        )
      } else {
        # Document chunk — look up metadata from documents table
        doc_filename <- results$doc_name[i]
        if (!is.na(doc_filename) && nchar(doc_filename) > 0) {
          tryCatch(
            {
              row <- DBI::dbGetQuery(
                con,
                "SELECT authors, year FROM documents WHERE filename = ? LIMIT 1",
                list(doc_filename)
              )
              if (nrow(row) > 0) {
                results$doc_authors[i] <- if (!is.na(row$authors[1])) row$authors[1] else NA_character_
                results$doc_year[i] <- if (!is.na(row$year[1])) as.integer(row$year[1]) else NA_integer_
              }
            },
            error = function(e) NULL
          )
        }
      }
    }
  } else {
    # No DB connection — set abstract titles to placeholder
    results$abstract_title[results$source_type == "abstract"] <- "[Abstract]"
  }

  results
}

#' Enrich retrieval results with stable source metadata from origin fields
#'
#' Later definition intentionally supersedes the legacy filename-first parser
#' above. Keep this parser ID-first for new stores and filename-based only as a
#' stale-store fallback.
enrich_retrieval_results <- function(results, con = NULL) {
  if (nrow(results) == 0 || !"origin" %in% names(results)) {
    return(results)
  }

  decoded <- lapply(results$origin, decode_origin_metadata)

  normalize_source_type <- function(decoded_origin) {
    source_type <- decoded_origin$source_type
    if (!is.na(source_type) && nzchar(source_type)) {
      if (source_type %in% c("pdf", "document")) {
        return("document")
      }
      if (identical(source_type, "abstract")) return("abstract")
    }
    if (grepl("^abstract:", decoded_origin$base_origin)) "abstract" else "document"
  }

  results$source_type <- vapply(decoded, normalize_source_type, character(1))
  results$source_id <- vapply(
    decoded,
    function(d) {
      if (!is.na(d$source_id) && nzchar(d$source_id)) d$source_id else NA_character_
    },
    character(1)
  )
  results$page_number <- vapply(decoded, function(d) d$page_number, integer(1))
  results$page_range <- vapply(
    decoded,
    function(d) {
      if (!is.na(d$page_range) && nzchar(d$page_range)) d$page_range else NA_character_
    },
    character(1)
  )
  results$section_hint <- vapply(
    decoded,
    function(d) {
      if (!is.na(d$section_hint) && nzchar(d$section_hint)) d$section_hint else "general"
    },
    character(1)
  )

  if (!"chunk_index" %in% names(results)) {
    results$chunk_index <- vapply(decoded, function(d) d$chunk_index, integer(1))
  }

  results$doc_name <- vapply(
    seq_along(decoded),
    function(i) {
      if (results$source_type[i] == "abstract") {
        return(NA_character_)
      }
      base_origin <- decoded[[i]]$base_origin
      if (grepl("^document:", base_origin)) {
        return(NA_character_)
      }
      sub("#page=\\d+.*$", "", base_origin)
    },
    character(1)
  )

  results$abstract_title <- NA_character_
  results$abstract_authors <- NA_character_
  results$abstract_year <- NA_integer_
  results$doc_authors <- NA_character_
  results$doc_year <- NA_integer_

  if (!is.null(con)) {
    for (i in seq_len(nrow(results))) {
      if (results$source_type[i] == "abstract") {
        abstract_id <- results$source_id[i]
        if (is.na(abstract_id) || !nzchar(abstract_id)) {
          abstract_id <- sub("#.*$", "", sub("^abstract:", "", decoded[[i]]$base_origin))
        }

        tryCatch(
          {
            row <- DBI::dbGetQuery(
              con,
              "SELECT title, authors, year FROM abstracts WHERE id = ? LIMIT 1",
              list(abstract_id)
            )
            if (nrow(row) > 0) {
              results$abstract_title[i] <- if (!is.na(row$title[1]) && nchar(row$title[1]) > 0) {
                row$title[1]
              } else {
                "[Abstract]"
              }
              results$abstract_authors[i] <- if (!is.na(row$authors[1])) row$authors[1] else NA_character_
              results$abstract_year[i] <- if (!is.na(row$year[1])) as.integer(row$year[1]) else NA_integer_
            } else {
              results$abstract_title[i] <- "[Abstract]"
            }
          },
          error = function(e) {
            results$abstract_title[i] <<- "[Abstract]"
          }
        )
      } else {
        doc_id <- results$source_id[i]
        if (!is.na(doc_id) && nzchar(doc_id)) {
          tryCatch(
            {
              row <- DBI::dbGetQuery(
                con,
                "SELECT filename, authors, year FROM documents WHERE id = ? LIMIT 1",
                list(doc_id)
              )
              if (nrow(row) > 0) {
                results$doc_name[i] <- if (!is.na(row$filename[1])) row$filename[1] else results$doc_name[i]
                results$doc_authors[i] <- if (!is.na(row$authors[1])) row$authors[1] else NA_character_
                results$doc_year[i] <- if (!is.na(row$year[1])) as.integer(row$year[1]) else NA_integer_
              }
            },
            error = function(e) NULL
          )
        }

        doc_filename <- results$doc_name[i]
        if (
          (is.na(results$doc_authors[i]) && is.na(results$doc_year[i])) &&
            !is.na(doc_filename) &&
            nchar(doc_filename) > 0
        ) {
          tryCatch(
            {
              row <- DBI::dbGetQuery(
                con,
                "SELECT filename, authors, year FROM documents WHERE filename = ? LIMIT 1",
                list(doc_filename)
              )
              if (nrow(row) > 0) {
                results$doc_name[i] <- if (!is.na(row$filename[1])) row$filename[1] else doc_filename
                results$doc_authors[i] <- if (!is.na(row$authors[1])) row$authors[1] else NA_character_
                results$doc_year[i] <- if (!is.na(row$year[1])) as.integer(row$year[1]) else NA_integer_
              }
            },
            error = function(e) NULL
          )
        }
      }
    }
  } else {
    results$abstract_title[results$source_type == "abstract"] <- "[Abstract]"
  }

  results
}

#' Retrieve chunks using ragnar's hybrid search
#'
#' Uses split VSS + BM25 retrieval with Reciprocal Rank Fusion (RRF).
#'
#' @param store RagnarStore object
#' @param query Search query (or character vector of queries for multi-query mode)
#' @param top_k Number of results per retrieval method per query
#' @param k RRF constant (default 60)
#' @param con Optional DuckDB connection for abstract title lookup
#' @return Data frame of matching chunks with metadata
retrieve_with_ragnar <- function(store, query, top_k = 5, k = 60, con = NULL) {
  # Support multiple queries (for RAG-Fusion)
  queries <- if (is.character(query) && length(query) > 1) query else list(query)

  ranked_lists <- list()

  for (q in queries) {
    # VSS retrieval
    vss_results <- tryCatch(
      {
        ragnar::ragnar_retrieve_vss(store, q, top_k = top_k)
      },
      error = function(e) {
        message("[ragnar] VSS retrieval failed: ", e$message)
        data.frame(text = character(), origin = character(), hash = character(), stringsAsFactors = FALSE)
      }
    )

    # BM25 retrieval (note: ragnar uses 'text' not 'query' for bm25)
    bm25_results <- tryCatch(
      {
        ragnar::ragnar_retrieve_bm25(store, text = q, top_k = top_k)
      },
      error = function(e) {
        message("[ragnar] BM25 retrieval failed: ", e$message)
        data.frame(text = character(), origin = character(), hash = character(), stringsAsFactors = FALSE)
      }
    )

    if (nrow(vss_results) > 0) {
      ranked_lists <- c(ranked_lists, list(vss_results))
    }
    if (nrow(bm25_results) > 0) ranked_lists <- c(ranked_lists, list(bm25_results))
  }

  # RRF merge all lists
  results <- rrf_merge(ranked_lists, k = k)

  # Rename 'text' to 'content' for consistency with downstream code
  if ("text" %in% names(results) && !"content" %in% names(results)) {
    names(results)[names(results) == "text"] <- "content"
  }

  # Enrich with metadata
  enrich_retrieval_results(results, con = con)
}

#' Build the ragnar store index after inserting chunks
#'
#' This must be called after inserting chunks to enable efficient search.
#'
#' @param store RagnarStore object
#' @return Invisibly returns the store
build_ragnar_index <- function(store) {
  ragnar::ragnar_store_build_index(store)
  invisible(store)
}
