# Roadmap courses: run.ps1 and config.ps1 read this. Each roadmap's courses are listed in roadmap order;
# Folder is the output folder name under <root>\Roadmaps (roadmap) and inside it (course).
@{
    Roadmaps = @(
        @{
            Slug    = 'data-engineer'
            Title   = 'Data Engineer'
            Folder  = 'Data Engineer . Senior+ · Interview prep · 6 months'
            Courses = @(
                @{ Slug = 'data-engineering-system-design'; Folder = '01 Data Engineering System Design' }
                @{ Slug = 'streaming-data-engineering';     Folder = '02 Streaming Data Engineering' }
                @{ Slug = 'sql';                            Folder = '03 Product SQL' }
                @{ Slug = 'data-modeling';                  Folder = '04 Data Modeling Interview' }
                @{ Slug = 'cloud-data-warehousing';         Folder = '05 Data Warehousing and Lakehouses' }
                @{ Slug = 'python-basics';                  Folder = '06 Python Basics' }
                @{ Slug = 'python-polars';                  Folder = '07 Python Polars for Data Analysis' }
                @{ Slug = 'data-pipelines';                 Folder = '08 Data Pipelines and Orchestration' }
                @{ Slug = 'apache-spark';                   Folder = '09 Apache Spark' }
                @{ Slug = 'snowflake';                      Folder = '10 Snowflake' }
                @{ Slug = 'knowledge-graphs';               Folder = '11 Knowledge Graphs' }
            )
        }
        @{
            Slug    = 'ai-engineer'
            Title   = 'AI Engineer'
            Folder  = 'AI Engineer . Senior+ · Interview prep · 6 months'
            Courses = @(
                @{ Slug = 'model-production';               Folder = '01 Model Production' }
                @{ Slug = 'ai-agent-system-design';         Folder = '02 AI Agent System Design' }
                @{ Slug = 'machine-learning-system-design'; Folder = '03 ML System Design' }
                @{ Slug = 'llm-architecture';               Folder = '04 LLM Architecture' }
                @{ Slug = 'forward-deployed-engineer';      Folder = '05 Forward Deployed Engineer Interview' }
                @{ Slug = 'pytorch';                        Folder = '06 PyTorch' }
                @{ Slug = 'knowledge-graphs';               Folder = '07 Knowledge Graphs' }
                @{ Slug = 'system-design';                  Folder = '08 System Design Interview' }
                @{ Slug = 'deep-learning';                  Folder = '09 Deep Learning' }
                @{ Slug = 'gpu-programming';                Folder = '10 GPU Programming' }
                @{ Slug = 'python-basics';                  Folder = '11 Python Basics' }
            )
        }
    )
}
